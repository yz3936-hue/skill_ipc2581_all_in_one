# Shared independent copper rules and bounded native process runner for v40.
# No guessed Film mapping and no modification of the original or copied SI BRD.
function ConvertFrom-SiLayerExtract([string]$text,[string]$expectedPath,[string]$workingDirectory) {
    $fields = @('LAYER_SORT','LAYER_SUBCLASS','LAYER_CONDUCTOR','LAYER_ARTWORK','LAYER_STACKUP_NAME','LAYER_STACKUP_TYPE')
    $columns = @{}; $headerSeen = $false; $jobSeen = $false; $declaredCount = 0
    $layers = New-Object 'Collections.Generic.List[object]'
    $names = @{}; $orders = @{}; $rows = 0
    if ($text.Length -gt 4MB) { throw 'extracta 層清單大小異常。' }
    foreach ($line in ($text -split '\r?\n')) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $parts = $line.Trim().Split([char]'!')
        if ($parts.Length -lt 3 -or $parts[-1] -ne '') { throw 'extracta 記錄格式不符，預期 A/J/S 與 ! 分隔。' }
        switch ($parts[0]) {
            'A' {
                if ($headerSeen -or $jobSeen -or $parts.Length -ne ($fields.Count + 2)) { throw 'extracta 欄位標頭缺漏或重複。' }
                for ($i=1; $i -lt ($parts.Length-1); $i++) {
                    $name = $parts[$i].Trim()
                    if ($fields -notcontains $name -or $columns.ContainsKey($name)) { throw "extracta 未知或重複欄位：$name" }
                    $columns[$name] = $i
                }
                $headerSeen = $true
            }
            'J' {
                if (!$headerSeen -or $jobSeen -or $rows -or $parts.Length -lt 14) { throw 'extracta 全板資訊缺漏或重複。' }
                $actual = $parts[1].Trim().Trim('"').Replace('/','\')
                if (![IO.Path]::IsPathRooted($actual)) { $actual = Join-Path $workingDirectory $actual }
                if (![string]::Equals([IO.Path]::GetFullPath($actual),[IO.Path]::GetFullPath($expectedPath),[StringComparison]::OrdinalIgnoreCase)) {
                    throw 'extracta 全板資訊不是本次 source.brd。'
                }
                if (![int]::TryParse($parts[11].Trim(),[ref]$declaredCount) -or $declaredCount -lt 2 -or $declaredCount -gt 256) {
                    throw 'extracta 全板銅層數無法確認。'
                }
                $jobSeen = $true
            }
            'S' {
                if (!$jobSeen -or $parts.Length -ne ($fields.Count + 2)) { throw 'extracta 層記錄欄位數不符。' }
                $rows++
                if ($rows -gt 4096) { throw 'extracta 層記錄數異常。' }
                $stack = $parts[$columns['LAYER_STACKUP_NAME']].Trim()
                $stackType = $parts[$columns['LAYER_STACKUP_TYPE']].Trim()
                if ($stack -ine 'PRIMARY' -or $stackType -ine 'RIGID') { throw '多區域／非單一剛性疊構，改用 Editor 確認。' }
                $conductor = $parts[$columns['LAYER_CONDUCTOR']].Trim()
                $artwork = $parts[$columns['LAYER_ARTWORK']].Trim()
                if ($conductor -notin @('YES','NO')) { throw "extracta 未知導體標記：$conductor" }
                if ($conductor -ieq 'NO') {
                    if ($artwork -ne '') { throw 'extracta 非導體的 Artwork 欄位不符。' }
                    continue
                }
                $name = $parts[$columns['LAYER_SUBCLASS']].Trim()
                $sort = 0
                if (!$name -or $name -match '[\t\r\n!\\/]' -or $names.ContainsKey($name)) { throw "extracta 銅層名稱缺漏或重複：$name" }
                if (![int]::TryParse($parts[$columns['LAYER_SORT']].Trim(),[ref]$sort) -or $sort -lt 0 -or $orders.ContainsKey($sort)) {
                    throw 'extracta 銅層順序缺漏或重複。'
                }
                if ($artwork -notin @('POSITIVE','NEGATIVE')) { throw "extracta 銅層正負片無法確認：$name" }
                $names[$name] = $true; $orders[$sort] = $true
                $layers.Add([pscustomobject]@{Name=$name; Sort=$sort; Polarity=$artwork.ToUpperInvariant()})
            }
            default { throw 'extracta 回報非預期的記錄種類。' }
        }
    }
    if (!$jobSeen -or $layers.Count -ne $declaredCount) { throw "extracta 銅層清單不完整：全板 $declaredCount 層，列出 $($layers.Count) 層。" }
    $sorted = @($layers | Sort-Object Sort)
    if ($sorted[0].Name -ine 'TOP' -or $sorted[-1].Name -ine 'BOTTOM') { throw '無法確認 TOP／BOTTOM 的實際銅層順序。' }
    return $sorted
}
function Assert-SiDirectCoverage($layers,$features,$facts) {
    if (!$facts -or $facts.RootName -cne 'IPC-2581' -or $facts.Revision -cne 'A' -or
        $facts.HeaderCount -ne 1 -or $facts.Units -cne 'INCH' -or $facts.StepCount -ne 1 -or $facts.StackupCount -ne 1) {
        throw 'XML 結構、單位或疊構無法確認，使用原準備流程。'
    }
    $definitions = @{}; $copper = @{}
    foreach ($definition in $facts.Layers) {
        $name = [string]$definition.Name
        if (!$name -or $definitions.ContainsKey($name)) { throw 'XML 層定義名稱缺漏或重複。' }
        $definitions[$name] = $definition
        if ($definition.Function -in @('CONDUCTOR','PLANE')) { $copper[$name] = $definition }
    }
    $missing = @()
    for ($i=0; $i -lt $layers.Count; $i++) {
        $layer = $layers[$i]; $name = $layer.Name
        if (!$copper.ContainsKey($name) -or !$features.ContainsKey($name)) { $missing += $name; continue }
        $side = 'INTERNAL'
        if ($i -eq 0) { $side = 'TOP' } elseif ($i -eq ($layers.Count-1)) { $side = 'BOTTOM' }
        if ($copper[$name].Side -ine $side -or $copper[$name].Polarity -ine $layer.Polarity) {
            throw "XML 銅層方向／正負片不符：$name"
        }
    }
    if ($missing.Count) { throw ('直接匯出缺少可對應的銅層圖形：' + ($missing -join '、') + '；不依層數或 L2 等縮寫猜測 Film。') }
    if ($copper.Count -ne $layers.Count) { throw 'XML 銅層定義與 extracta 清單數量不符。' }
    $stackCopper = @($facts.StackupLayers | Where-Object { $copper.ContainsKey([string]$_) })
    if ($stackCopper.Count -ne $layers.Count) { throw 'XML 疊構銅層缺漏或重複。' }
    for ($i=0; $i -lt $layers.Count; $i++) {
        if ($stackCopper[$i] -ine $layers[$i].Name) { throw 'XML 銅層順序與 extracta 不符。' }
    }
    # All feature references must be defined. Unknown copper-like film names are not guessed.
    foreach ($name in $features.Keys) {
        if (!$definitions.ContainsKey($name)) { throw "XML 圖形指向未定義層：$name" }
    }
}
# Pure rule tests run once on the user's Windows host before enabling direct mode.
function Test-SiDirectRules {
    $path = Join-Path ([IO.Path]::GetTempPath()) 'IPC_v38_test\source.brd'
    $directory = [IO.Path]::GetDirectoryName($path)
    $head = 'A!LAYER_SORT!LAYER_SUBCLASS!LAYER_CONDUCTOR!LAYER_ARTWORK!LAYER_STACKUP_NAME!LAYER_STACKUP_TYPE!'
    $job = 'J!' + $path.Replace('\','/') + '!date!0!0!1!1!0.001!mils!!62 mil!4!UP TO DATE!'
    $rows = @('S!1!TOP!YES!POSITIVE!PRIMARY!RIGID!', 'S!2!!NO!!PRIMARY!RIGID!',
        'S!3!L2!YES!POSITIVE!PRIMARY!RIGID!', 'S!4!!NO!!PRIMARY!RIGID!',
        'S!5!L3!YES!NEGATIVE!PRIMARY!RIGID!', 'S!6!!NO!!PRIMARY!RIGID!',
        'S!7!BOTTOM!YES!POSITIVE!PRIMARY!RIGID!')
    $good = (@($head,$job) + $rows) -join "`r`n"
    $layers = @(ConvertFrom-SiLayerExtract $good $path $directory)
    if ($layers.Count -ne 4 -or $layers[2].Name -ne 'L3' -or $layers[2].Polarity -ne 'NEGATIVE') { throw '獨立銅層解析自我檢查失敗。' }
    $badTexts = @(
        $good.Replace($rows[6],''),
        $good.Replace('!4!UP TO DATE!','!5!UP TO DATE!'),
        $good.Replace('!L3!YES!','!L2!YES!'),
        $good.Replace('S!5!L3','S!3!L3'),
        $good.Replace('!YES!','!MAYBE!'),
        $good.Replace('!PRIMARY!RIGID!','!FLEX_ZONE!FLEX!'),
        $good.Replace('!NEGATIVE!','!UNKNOWN!'),
        $good.Replace('source.brd','other.brd'),
        $good.Replace($head,$head + "`r`n" + $head),
        $good.Replace($job,''),
        $good.Replace('!TOP!YES!','!!YES!'),
        $good.Replace('!7!BOTTOM!','!0!BOTTOM!'),
        ($good + "`r`nERROR: truncated")
    )
    foreach ($bad in $badTexts) {
        $rejected = $false
        try { $null = @(ConvertFrom-SiLayerExtract $bad $path $directory) } catch { $rejected = $true }
        if (!$rejected) { throw '獨立銅層拒絕案例未阻擋。' }
    }
    $makeFacts = {
        [pscustomobject]@{ RootName='IPC-2581'; Revision='A'; HeaderCount=1; Units='INCH'; StepCount=1; StackupCount=1;
            Layers=@(
                [pscustomobject]@{Name='TOP';Function='CONDUCTOR';Side='TOP';Polarity='POSITIVE'},
                [pscustomobject]@{Name='DIELECTRIC';Function='DIELPREG';Side='INTERNAL';Polarity='POSITIVE'},
                [pscustomobject]@{Name='L2';Function='PLANE';Side='INTERNAL';Polarity='POSITIVE'},
                [pscustomobject]@{Name='L3';Function='CONDUCTOR';Side='INTERNAL';Polarity='NEGATIVE'},
                [pscustomobject]@{Name='BOTTOM';Function='CONDUCTOR';Side='BOTTOM';Polarity='POSITIVE'});
            StackupLayers=@('TOP','DIELECTRIC','L2','L3','BOTTOM') }
    }
    $features = @{TOP=$true; L2=$true; L3=$true; BOTTOM=$true}
    Assert-SiDirectCoverage $layers $features (& $makeFacts)
    $mutations = @(
        { param($f,$g) $g.Remove('L3') },
        { param($f,$g) $f.Layers[2].Name='INNER2' },
        { param($f,$g) $f.StackupLayers=@('TOP','L3','L2','BOTTOM') },
        { param($f,$g) $f.StackupLayers=@('TOP','L2','L3','L3','BOTTOM') },
        { param($f,$g) $f.Layers[0].Side='BOTTOM' },
        { param($f,$g) $f.Layers[3].Polarity='POSITIVE' },
        { param($f,$g) $f.Layers += $f.Layers[0] },
        { param($f,$g) $g['UNDEFINED']=$true },
        { param($f,$g) $f.Units='MILLIMETER' },
        { param($f,$g) $f.StepCount=2 },
        { param($f,$g) $f.StackupCount=2 },
        { param($f,$g) $f.Revision='B' }
    )
    foreach ($mutation in $mutations) {
        $facts = & $makeFacts; $f = $features.Clone(); & $mutation $facts $f
        $rejected = $false
        try { Assert-SiDirectCoverage $layers $f $facts } catch { $rejected = $true }
        if (!$rejected) { throw 'XML 銅層拒絕案例未阻擋。' }
    }
}
function Assert-SiExportLog([string]$log) {
    Check-LogRelease $log '匯出'
    if ($log -notmatch 'a2ipc2581 complete\.' -or $log -notmatch 'IPC2581 version:\s*IPC2581-A' -or
        $log -match '(?im)^\s*(?:FATAL|ERROR)\b') { throw '匯出紀錄驗證失敗，請查看 ipc2581_out.log。' }
}
function Invoke-SiDirectProcess([string]$exe,[string]$arguments,[string]$directory,[string]$label,[int]$timeoutSeconds) {
    if ($script:cancelled) { throw '已取消本批次。' }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $exe; $psi.Arguments = $arguments; $psi.WorkingDirectory = $directory
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = $true
    Set-CadenceEnvironment $psi $script:editor
    $p = New-Object Diagnostics.Process; $p.StartInfo = $psi
    $started = $false; $outTask = $null; $errTask = $null; $clock = [Diagnostics.Stopwatch]::StartNew()
    $result = [ordered]@{Program=$exe; Arguments=$arguments; Directory=$directory; Status='starting'; ExitCode=$null; ElapsedMs=0; Error=$null}
    Add-Content -LiteralPath (Join-Path $directory 'commands.txt') -Value ('"' + $exe + '" ' + $arguments)
    try {
        [void]$p.Start(); $started = $true; $result.PID = $p.Id; $p.StandardInput.Close()
        $outTask = $p.StandardOutput.ReadToEndAsync(); $errTask = $p.StandardError.ReadToEndAsync()
        $next = 20
        while (!$p.WaitForExit(150)) {
            [Windows.Forms.Application]::DoEvents()
            if ($script:cancelled) { throw '已取消 SI 直接匯出。' }
            if ($script:session -and $script:session.HasExited) { throw 'SI 直接匯出期間 Editor 已結束。' }
            if ($clock.Elapsed.TotalSeconds -ge $timeoutSeconds) { throw "$label 超過 $timeoutSeconds 秒。" }
            if ($clock.Elapsed.TotalSeconds -ge $next) { Note "SI 直接匯出：$label 已等候 $next 秒。"; $next += 20 }
        }
        $result.ExitCode = $p.ExitCode; $result.Status = 'exited'
        if (!$outTask.Wait(2000) -or !$errTask.Wait(2000)) { $script:directProcessUnclosed = $true; throw 'SI 直接匯出輸出串流未結束。' }
        return [pscustomobject]@{ExitCode=$p.ExitCode; Stdout=$outTask.Result; Stderr=$errTask.Result}
    } catch {
        $result.Status = 'stopped'; $result.Error = $_.Exception.Message
        throw
    } finally {
        if ($started) {
            try {
                if (!$p.HasExited) { $p.Kill(); if (!$p.WaitForExit(3000)) { $script:directProcessUnclosed = $true } }
            } catch { $script:directProcessUnclosed = $true }
        }
        $clock.Stop(); $result.ElapsedMs = $clock.ElapsedMilliseconds
        foreach ($pair in @(@($outTask,'stdout'),@($errTask,'stderr'))) {
            if ($pair[0] -and $pair[0].IsCompleted -and !$pair[0].IsFaulted -and !$pair[0].IsCanceled) {
                [IO.File]::WriteAllText((Join-Path $directory ($label + '_' + $pair[1] + '.txt')),$pair[0].Result,[Text.Encoding]::UTF8)
            }
        }
        $p.Dispose()
        [pscustomobject]$result | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $directory ($label + '_process.json')) -Encoding UTF8
    }
}
function Assert-SiExtractTool([string]$directory) {
    if ($script:extractCapabilityChecked) {
        if ($script:extractCapabilityError) { throw $script:extractCapabilityError }
        return
    }
    $script:extractCapabilityChecked = $true
    try {
        Test-SiDirectRules
        Note 'SI 直接匯出規則自我檢查通過。'
        $script:extractor = Join-Path ([IO.Path]::GetDirectoryName($script:editor)) 'extracta.exe'
        if (!(Test-Path -LiteralPath $script:extractor -PathType Leaf)) { throw '所選 Allegro 同目錄缺少 extracta.exe。' }
        $r = Invoke-SiDirectProcess $script:extractor '-version' $directory 'extracta_version' 20
        $text = $r.Stdout + [Environment]::NewLine + $r.Stderr
        $pattern = '(?<![0-9.])' + [regex]::Escape($script:runRelease) + '(?![0-9])'
        if ($r.ExitCode -ne 0 -or $text -notmatch $pattern) { throw '無法確認 extracta 為所選執行版本；保留版本輸出供排查。' }
    } catch { $script:extractCapabilityError = $_.Exception.Message; throw }
}
