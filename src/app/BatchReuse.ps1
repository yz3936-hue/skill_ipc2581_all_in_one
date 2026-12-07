# Reuse only fully delivered results for identical inputs within this invocation.
function Get-ReuseHash([string]$path) {
    $before=Get-Item -LiteralPath $path -ErrorAction Stop
    if ($before.PSIsContainer) { throw '重用檢查預期為檔案。' }
    $length=$before.Length;$stamp=$before.LastWriteTimeUtc.Ticks
    $hash=(Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash
    $after=Get-Item -LiteralPath $path -ErrorAction Stop
    if ($after.Length -ne $length -or $after.LastWriteTimeUtc.Ticks -ne $stamp) { throw ('內容檢查期間檔案改變：'+$path) }
    return $hash
}
function Get-ReuseContext {
    $bin=[IO.Path]::GetDirectoryName($script:editor)
    $tools=@($script:editor,$script:exporter,$script:importer,(Join-Path $bin 'extracta.exe'),(Join-Path $bin 'techfile.exe'),(Join-Path $bin 'artwork.exe'))
    $identity=@($tools | ForEach-Object {
        $p=[IO.Path]::GetFullPath($_)
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            $f=Get-Item -LiteralPath $p
            [pscustomobject]@{Path=$p;Length=$f.Length;WriteTicks=$f.LastWriteTimeUtc.Ticks}
        } else { [pscustomobject]@{Path=$p;Length=-1;WriteTicks=0} }
    })
    return ([ordered]@{Release=$script:runRelease;Options=$script:siExportOptions;Tools=$identity} | ConvertTo-Json -Depth 5 -Compress)
}
function New-ReuseIdentity([string]$sourceHash,[string]$finalHash,[string]$propertyHash,[string]$context) {
    $text=$sourceHash+'|'+$finalHash+'|'+$propertyHash+'|'+$context
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $key=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))).Replace('-','') }
    finally { $sha.Dispose() }
    return [pscustomobject]@{Key=$key;SourceHash=$sourceHash;FinalHash=$finalHash;PropertyHash=$propertyHash;Context=$context}
}
function Get-ReusePropertyHash([string]$source) {
    $p=Join-Path ([IO.Path]::GetDirectoryName($source)) 'ipc2581_attr_config.atr'
    if (Test-Path -LiteralPath $p -PathType Leaf) { return (Get-ReuseHash $p) }
    return 'NONE'
}
function Get-ReuseInputIdentity([string]$source,[string]$target,[string]$context) {
    return (New-ReuseIdentity (Get-ReuseHash $source) (Get-ReuseHash $target) (Get-ReusePropertyHash $source) $context)
}
function Assert-ReuseIdentity($actual,$expected) {
    if (!$actual -or !$expected -or $actual.Key -cne $expected.Key -or
        $actual.SourceHash -cne $expected.SourceHash -or $actual.FinalHash -cne $expected.FinalHash -or
        $actual.PropertyHash -cne $expected.PropertyHash -or $actual.Context -cne $expected.Context) {
        throw '同批次輸入或執行工具已改變，停止重用；請重新執行以處理新的內容。'
    }
}
function New-ReusePlan($requests,[string]$target,[string]$context,[bool]$enabled) {
    $groups=New-Object 'Collections.Generic.List[object]'
    $aliases=New-Object 'Collections.Generic.List[object]'
    $seen=@{};$finalHash=$null
    if ($enabled) { $finalHash=Get-ReuseHash $target }
    foreach ($request in $requests) {
        if ($script:cancelled) { throw '已取消同批次內容檢查。' }
        $identity=$null
        if ($enabled) {
            $identity=New-ReuseIdentity (Get-ReuseHash $request.Source) $finalHash (Get-ReusePropertyHash $request.Source) $context
        }
        if ($enabled -and $seen.ContainsKey($identity.Key)) {
            $aliases.Add([pscustomobject]@{Request=$request;Group=$seen[$identity.Key];Identity=$identity})
        } else {
            $group=[pscustomobject]@{Request=$request;Identity=$identity;Output=$null;OutputHash=$null;Job=$null;Batch=$null}
            $groups.Add($group)
            if ($enabled) { $seen[$identity.Key]=$group }
        }
    }
    return [pscustomobject]@{Enabled=$enabled;RequestCount=@($requests).Count;Groups=$groups.ToArray();Aliases=$aliases.ToArray()}
}
function Copy-ReuseOutput([string]$verifiedOutput,[string]$expectedHash,[string]$source,[string]$target,[string]$tag) {
    if ($script:cancelled) { throw '已取消成品重用。' }
    if ([string]::IsNullOrWhiteSpace($expectedHash) -or (Get-ReuseHash $verifiedOutput) -cne $expectedHash) { throw '待重用的已驗證成品已變更，停止。' }
    $stem=[IO.Path]::GetFileNameWithoutExtension($target)+'_final+'+[IO.Path]::GetFileNameWithoutExtension($source)
    if (![string]::IsNullOrWhiteSpace($tag)) { $stem+='_'+$tag }
    $dest=[IO.Path]::GetDirectoryName($target);$out=Join-Path $dest ($stem+'.brd');$n=2
    while ([IO.File]::Exists($out)) { $out=Join-Path $dest ($stem+'_'+$n+'.brd');$n++ }
    [IO.File]::Copy($verifiedOutput,$out,$false)
    if ((Get-ReuseHash $out) -cne $expectedHash) {
        Remove-Item -LiteralPath $out -ErrorAction Stop
        throw '重用成品複製驗證失敗，停止交付。'
    }
    return $out
}
function Assert-ReuseCompleted($g) {
        # Wait until every canonical Editor has exited normally. No old-run cache.
        $exitPath=Join-Path $g.Batch 'editor_exit_status.json'
        $status=[IO.File]::ReadAllText($exitPath,[Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($status.Alive -or $null -eq $status.ExitCode -or $status.ExitCode -ne 0 -or $status.ForcedAfterDelivery) { throw '原工作 Editor 非正常結束，不重用成品。' }
        foreach ($marker in @('delivered','job_finished','overlay_saved.open')) {
            if (!(Test-Path -LiteralPath (Join-Path $g.Job $marker) -PathType Leaf)) { throw '原工作尚未完成存檔重開及交付，不重用成品。' }
        }
        $color=[IO.File]::ReadAllText((Join-Path $g.Job 'colors_verified.txt'),[Text.Encoding]::UTF8)
        if ($color -notmatch '(?m)^FINAL_COLORS_UNCHANGED\s*$' -or $color -notmatch '(?m)^IPC_YELLOW_VERIFIED\s*$') { throw '原工作顏色驗證缺漏，不重用成品。' }
        if ([string]::IsNullOrWhiteSpace($g.OutputHash) -or (Get-ReuseHash $g.Output) -cne $g.OutputHash) { throw '原工作成品已變更，不重用成品。' }
}
function Publish-ReusedOutputs($plan,[string]$target) {
    foreach ($alias in $plan.Aliases) {
        [Windows.Forms.Application]::DoEvents()
        if ($script:cancelled) { throw '已停止後續重用成品。' }
        $g=$alias.Group;$r=$alias.Request
        Assert-ReuseCompleted $g
        $context=Get-ReuseContext
        Assert-ReuseIdentity (Get-ReuseInputIdentity $r.Source $target $context) $alias.Identity
        $folder=Join-Path $g.Batch ('REUSE_{0:D3}' -f $r.Row)
        [void][IO.Directory]::CreateDirectory($folder)
        $watch=[Diagnostics.Stopwatch]::StartNew()
        $out=Copy-ReuseOutput $g.Output $g.OutputHash $r.Source $target $r.Tag
        try { Assert-ReuseIdentity (Get-ReuseInputIdentity $r.Source $target (Get-ReuseContext)) $alias.Identity }
        catch { Remove-Item -LiteralPath $out -ErrorAction Stop; throw }
        [pscustomobject]@{
            ToolVersion='49.4';Mode='reused_result';Row=$r.Row;Source=$r.Source;Final=$target;Tag=$r.Tag
            Identity=$alias.Identity;CanonicalJob=$g.Job;CanonicalOutput=$g.Output;Output=$out;OutputHash=$g.OutputHash
            InputAndOutputHashesVerified=$true;ElapsedMs=$watch.ElapsedMilliseconds;TimeUtc=[DateTime]::UtcNow.ToString('o')
        } | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $folder 'reuse_result.json') -Encoding UTF8
        $script:result=$out;$script:resultEditor=$script:editor;$script:resultRelease=$script:runRelease;$open.Enabled=$true
        Stage 4 ('相同 SI／Final／屬性與工具設定，重用本批次已驗證成品：'+$out)
        $script:offset+=4
    }
}
