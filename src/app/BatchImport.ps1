# v35: independent input/output files. No native IPC2581 In form is invoked.
# Arguments confirmed by the user's 17.4 ipc2581_in -help report.
function Invoke-ImportProcess([string]$arguments,[string]$label,[int]$timeoutSeconds) {
    if ($script:cancelled) { throw '已取消本批次。' }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $script:importer
    $psi.Arguments = $arguments
    $psi.WorkingDirectory = $script:job
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    Set-CadenceEnvironment $psi $script:editor
    Add-Content -LiteralPath (JobPath 'commands.txt') -Value ('"' + $script:importer + '" ' + $arguments)
    $p = New-Object Diagnostics.Process
    $p.StartInfo = $psi
    $started = $false; $outTask = $null; $errTask = $null
    $result = [ordered]@{Arguments=$arguments; Program=$script:importer; Status='starting'; ExitCode=$null}
    try {
        [void]$p.Start(); $started = $true
        $p.StandardInput.Close()
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        $clock = [Diagnostics.Stopwatch]::StartNew(); $next = 30
        while (!$p.WaitForExit(150)) {
            [Windows.Forms.Application]::DoEvents()
            if ($script:cancelled) { throw '已取消批次匯入，保留工作資料。' }
            if ($script:session -and $script:session.HasExited) { throw '批次匯入期間專用 Editor 已結束，停止後續驗證。' }
            if ($clock.Elapsed.TotalSeconds -ge $timeoutSeconds) { throw "$label 超過 $timeoutSeconds 秒，停止本次程序並保留工作資料。" }
            if ($clock.Elapsed.TotalSeconds -ge $next) { Note "批次匯入已等候 $next 秒；可按停止本批次。"; $next += 30 }
        }
        $result.ElapsedMs = $clock.ElapsedMilliseconds
        $result.ExitCode = $p.ExitCode
        $result.Status = 'exited'
        if (!$outTask.Wait(2000) -or !$errTask.Wait(2000)) { throw '批次匯入輸出串流未結束，保留工作資料。' }
        $result.Stdout = $outTask.Result
        $result.Stderr = $errTask.Result
        return [pscustomobject]$result
    } catch {
        $result.Status = 'stopped'
        $result.Error = $_.Exception.Message
        throw
    } finally {
        if ($started) {
            try { if (!$p.HasExited) { $p.Kill(); [void]$p.WaitForExit(3000) } } catch {}
        }
        foreach ($pair in @(@($outTask,'stdout'),@($errTask,'stderr'))) {
            if ($pair[0] -and $pair[0].IsCompleted -and !$pair[0].IsFaulted -and !$pair[0].IsCanceled) {
                [IO.File]::WriteAllText((JobPath ($label + '_' + $pair[1] + '.txt')),$pair[0].Result,[Text.Encoding]::UTF8)
            }
        }
        $p.Dispose()
        [pscustomobject]$result | Select-Object Program,Arguments,Status,ExitCode,ElapsedMs,Error |
            ConvertTo-Json | Set-Content -LiteralPath (JobPath ($label + '_process.json')) -Encoding UTF8
    }
}
function Assert-ImportOptions {
    if ($script:importCapabilityChecked) { return }
    $r = Invoke-ImportProcess '-help' 'import_help' 20
    $help = $r.Stdout + [Environment]::NewLine + $r.Stderr
    if ($r.ExitCode -ne 0) { throw '無法取得所選版本的 IPC 匯入參數，請查看 import_help 記錄。' }
    foreach ($pattern in @(
        '(?is)\[-g\]\s*Import layer features',
        '(?is)\[-i\s+<input (?:board file|allegro database)>\]',
        '(?is)\[-o\s+<output (?:board file|allegro database)>\]',
        '(?is)\[-x\]\s*Import layer stackup\s+Default:\s*Off\b')) {
        if ($help -notmatch $pattern) { throw '所選版本的匯入參數說明與已確認格式不同，停止；請提供 import_help_stdout.txt。' }
    }
    $script:importCapabilityChecked = $true
    Note '已確認本機匯入工具支援圖形匯入與獨立輸入／輸出檔案。'
}
function Assert-ImportLogPath([string]$log,[string]$field,[string]$expected) {
    $matches = [regex]::Matches($log,('(?im)^' + [regex]::Escape($field) + ':[ \t]*(.+?)[ \t]*\r?$'))
    if ($matches.Count -ne 1) { throw "匯入紀錄缺少唯一的 $field 路徑。" }
    $actual = $matches[0].Groups[1].Value.Trim().Trim('"').Replace('/','\')
    if (![IO.Path]::IsPathRooted($actual)) { $actual = Join-Path $script:job $actual }
    if (![string]::Equals([IO.Path]::GetFullPath($actual),[IO.Path]::GetFullPath($expected),[StringComparison]::OrdinalIgnoreCase)) {
        throw "匯入紀錄的 $field 與本次工作副本不符。"
    }
}
function Import-FinalBatch {
    # checked is emitted only after the Editor has switched away from target.brd.
    if (!(Test-Path -LiteralPath (JobPath 'target_released'))) { throw '尚未確認 Final 副本已釋放，停止外部匯入。' }
    if ($script:session.HasExited) { throw '專用 Editor 已結束，未啟動匯入。' }
    Assert-ImportOptions
    $inputBoard = JobPath 'target.brd'
    $outputBoard = JobPath 'imported.brd'
    if (Test-Path -LiteralPath $outputBoard) { throw '批次匯入輸出已存在，停止以避免覆寫。' }
    if (!(Test-Path -LiteralPath $inputBoard -PathType Leaf) -or !(Test-Path -LiteralPath (JobPath 'source.xml') -PathType Leaf)) {
        throw '批次匯入缺少 Final 副本或 XML。'
    }
    $inputHash = (Get-FileHash -LiteralPath $inputBoard -Algorithm SHA256).Hash
    # -g = layer features; omit -x = no stackup import. Names are fixed in a fresh job directory.
    $r = Invoke-ImportProcess 'source.xml -g -i target.brd -o imported.brd' 'import_batch' 1800
    if ($r.ExitCode -ne 0) { throw "IPC 批次匯入退出碼 $($r.ExitCode)，請查看 import_batch 與 ipc2581_in.log。" }
    if (!(Test-Path -LiteralPath (JobPath 'ipc2581_in.log') -PathType Leaf)) { throw '未產生本次 IPC 匯入紀錄。' }
    $log = TextFile 'ipc2581_in.log'
    Check-LogRelease $log '匯入'
    foreach ($pattern in @('(?im)^Import layer stackup\?:\s*NO\s*$',
        '(?im)^Import layer features\?:\s*YES\s*$','ipc2581 import complete\.')) {
        if ($log -notmatch $pattern) { throw '批次匯入選項或完成紀錄不符，停止交付。' }
    }
    if ($log -match '(?im)^\s*(?:ERROR|FATAL)\b') { throw '匯入紀錄含錯誤，停止交付。' }
    Assert-ImportLogPath $log 'Input file' $inputBoard
    Assert-ImportLogPath $log 'Output file' $outputBoard
    Assert-ImportLogPath $log 'IPC2581 file' (JobPath 'source.xml')
    if ((Get-FileHash -LiteralPath $inputBoard -Algorithm SHA256).Hash -ne $inputHash) { throw '匯入程序改動了輸入 Final 副本，停止並保留紀錄。' }
    if (!(Test-Path -LiteralPath $outputBoard -PathType Leaf) -or (Get-Item -LiteralPath $outputBoard).Length -eq 0) {
        throw '匯入未產生有效大小的 imported.brd。'
    }
    if ((Get-FileHash -LiteralPath $outputBoard -Algorithm SHA256).Hash -eq $inputHash) { throw '批次匯入輸出與輸入相同，未確認寫入圖形。' }
    Note '批次匯入完成；正在重新開啟結果，核對 IPC 層並設定黃色。'
    Signal 'import.go'
}
