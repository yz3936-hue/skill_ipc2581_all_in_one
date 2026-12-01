function Test-BatchReuseRules {
    $dir=Join-Path ([IO.Path]::GetTempPath()) ('IPC2581_reuse_test_'+[Guid]::NewGuid().ToString('N'))
    $previousCancel=$script:cancelled;$script:cancelled=$false
    try {
        [void][IO.Directory]::CreateDirectory($dir)
        foreach ($n in @('a','b','c')) { [void][IO.Directory]::CreateDirectory((Join-Path $dir $n)) }
        $a=Join-Path $dir 'a\board.brd';$b=Join-Path $dir 'b\renamed.brd';$c=Join-Path $dir 'c\board.brd';$target=Join-Path $dir 'final.brd'
        [IO.File]::WriteAllText($a,'board A');[IO.File]::WriteAllText($b,'board A');[IO.File]::WriteAllText($c,'board C');[IO.File]::WriteAllText($target,'final')
        $requests=@([pscustomobject]@{Row=1;Source=$a;Tag='DDR'},[pscustomobject]@{Row=2;Source=$b;Tag='NAND'},[pscustomobject]@{Row=3;Source=$c;Tag=''})
        $plan=New-ReusePlan $requests $target 'tools-context' $true
        if ($plan.Groups.Count -ne 2 -or $plan.Aliases.Count -ne 1 -or $plan.Aliases[0].Request.Row -ne 2 -or
            $plan.Aliases[0].Group.Request.Row -ne 1) { throw '相同內容／不同內容的分組錯誤。' }
        $plan.Groups[0].Output='shared reference'
        if ($plan.Aliases[0].Group.Output -cne 'shared reference') { throw '分組未保留原工作參照。' }
        $off=New-ReusePlan $requests $target 'tools-context' $false
        if ($off.Groups.Count -ne 3 -or $off.Aliases.Count -ne 0) { throw '關閉重用仍合併工作。' }
        $expected=$plan.Groups[0].Identity
        Assert-ReuseIdentity (Get-ReuseInputIdentity $a $target 'tools-context') $expected
        foreach ($context in @('other-tools','other-release','other-export-options')) {
            $rejected=$false;try { Assert-ReuseIdentity (Get-ReuseInputIdentity $a $target $context) $expected } catch { $rejected=$true }
            if (!$rejected) { throw '工具／版本／參數不同仍可重用。' }
        }
        [IO.File]::WriteAllText($target,'changed final')
        $rejected=$false;try { Assert-ReuseIdentity (Get-ReuseInputIdentity $a $target 'tools-context') $expected } catch { $rejected=$true }
        if (!$rejected) { throw 'Final 改變仍可重用。' }
        [IO.File]::WriteAllText($target,'final');[IO.File]::WriteAllText($a,'changed source')
        $rejected=$false;try { Assert-ReuseIdentity (Get-ReuseInputIdentity $a $target 'tools-context') $expected } catch { $rejected=$true }
        if (!$rejected) { throw 'SI 改變仍可重用。' }
        [IO.File]::WriteAllText($a,'board A')
        $pa=Join-Path $dir 'a\ipc2581_attr_config.atr';$pb=Join-Path $dir 'b\ipc2581_attr_config.atr'
        [IO.File]::WriteAllText($pa,'props A');[IO.File]::WriteAllText($pb,'props B')
        $different=New-ReusePlan $requests $target 'tools-context' $true
        if ($different.Groups.Count -ne 3 -or $different.Aliases.Count) { throw '不同屬性被合併。' }
        $rejected=$false;try { Assert-ReuseIdentity (Get-ReuseInputIdentity $a $target 'tools-context') $expected } catch { $rejected=$true }
        if (!$rejected) { throw '屬性新增後仍採用舊身份。' }
        [IO.File]::WriteAllText($pb,'props A')
        $same=New-ReusePlan $requests $target 'tools-context' $true
        if ($same.Groups.Count -ne 2 -or $same.Aliases.Count -ne 1) { throw '相同屬性內容未正確分組。' }
        $out=Join-Path $dir 'verified.brd';[IO.File]::WriteAllText($out,'verified result');$hash=Get-ReuseHash $out
        $copied=Copy-ReuseOutput $out $hash $b $target 'NAND'
        if ([IO.Path]::GetFileName($copied) -cne 'final_final+renamed_NAND.brd' -or (Get-ReuseHash $copied) -cne $hash) { throw '重用成品命名或複製失敗。' }
        [IO.File]::WriteAllText($copied,'existing output')
        $again=Copy-ReuseOutput $out $hash $b $target 'NAND'
        if ([IO.Path]::GetFileName($again) -cne 'final_final+renamed_NAND_2.brd' -or [IO.File]::ReadAllText($copied) -cne 'existing output') { throw '重用覆蓋既有成品。' }
        $plain=Copy-ReuseOutput $out $hash $c $target ''
        if ([IO.Path]::GetFileName($plain) -cne 'final_final+board.brd') { throw '空標籤命名不符。' }
        $batch=Join-Path $dir 'batch';$job=Join-Path $batch 'SI_001';[void][IO.Directory]::CreateDirectory($job)
        $group=[pscustomobject]@{Batch=$batch;Job=$job;Output=$out;OutputHash=$hash}
        $statusFile=Join-Path $batch 'editor_exit_status.json'
        $good='{"Alive":false,"ExitCode":0,"ForcedAfterDelivery":false}'
        [IO.File]::WriteAllText($statusFile,$good)
        foreach ($name in @('delivered','job_finished','overlay_saved.open')) { [IO.File]::WriteAllText((Join-Path $job $name),'') }
        $colors=Join-Path $job 'colors_verified.txt';[IO.File]::WriteAllText($colors,"FINAL_COLORS_UNCHANGED`nIPC_YELLOW_VERIFIED`n")
        Assert-ReuseCompleted $group
        foreach ($bad in @('{"Alive":true,"ExitCode":0,"ForcedAfterDelivery":false}','{"Alive":false,"ExitCode":1,"ForcedAfterDelivery":false}','{"Alive":false,"ExitCode":0,"ForcedAfterDelivery":true}','{"Alive":false}')) {
            [IO.File]::WriteAllText($statusFile,$bad)
            $rejected=$false;try { Assert-ReuseCompleted $group } catch { $rejected=$true }
            if (!$rejected) { throw '未正常結束仍重用。' }
        }
        [IO.File]::WriteAllText($statusFile,$good)
        foreach ($name in @('delivered','job_finished','overlay_saved.open')) {
            $marker=Join-Path $job $name;Remove-Item -LiteralPath $marker
            $rejected=$false;try { Assert-ReuseCompleted $group } catch { $rejected=$true }
            if (!$rejected) { throw '未完成原工作仍重用。' }
            [IO.File]::WriteAllText($marker,'')
        }
        [IO.File]::WriteAllText($colors,'FINAL_COLORS_UNCHANGED')
        $rejected=$false;try { Assert-ReuseCompleted $group } catch { $rejected=$true }
        if (!$rejected) { throw '缺少 IPC 黃色檢查仍重用。' }
        [IO.File]::WriteAllText($colors,"FINAL_COLORS_UNCHANGED`nIPC_YELLOW_VERIFIED`n")
        [IO.File]::WriteAllText($out,'modified result')
        $rejected=$false;try { Assert-ReuseCompleted $group } catch { $rejected=$true }
        if (!$rejected) { throw '已驗證成品變更後仍重用。' }
        $rejected=$false;try { $null=Copy-ReuseOutput $out $hash $b $target 'NAND' } catch { $rejected=$true }
        if (!$rejected) { throw '變更成品仍被複製。' }
        $script:cancelled=$true
        $rejected=$false;try { $null=New-ReusePlan $requests $target 'tools-context' $true } catch { $rejected=$true }
        if (!$rejected) { throw '取消後仍建立工作。' }
    } finally {
        $script:cancelled=$previousCancel
        if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    }
}
