# Verified Film snapshot parsing and native Mapping capability checks.
function ConvertFrom-FilmSnapshot([string]$text) {
    $header = '# layer' + "`tfilm`tipc_domain`texpected_mapping`tcategory"
    $lines = @($text -split '\r?\n' | Where-Object { $_ -ne '' })
    if ($lines.Count -lt 3 -or $lines[0] -cne $header) { throw 'Film 設定記錄標頭或資料缺漏。' }
    $layers = @{}; $films = @{}; $rows = @()
    foreach ($line in $lines[1..($lines.Count-1)]) {
        $p = $line.Split([char]9)
        if ($p.Length -ne 5 -or [string]::IsNullOrWhiteSpace($p[0]) -or [string]::IsNullOrWhiteSpace($p[1]) -or
            $p[0] -cne $p[0].Trim() -or $p[1] -cne $p[1].Trim() -or
            $p[2] -cnotin @('YES','NO') -or $p[3] -cnotin @('YES','NO') -or $p[4] -cnotin @('outer','inner')) {
            throw 'Film 設定記錄格式不符。'
        }
        if ($layers.ContainsKey($p[0]) -or $films.ContainsKey($p[1])) { throw 'Film 設定有重複銅層或 Film。' }
        $layers[$p[0]]=$true; $films[$p[1]]=$true
        $rows += [pscustomobject]@{Layer=$p[0]; Film=$p[1]; Domain=($p[2] -ceq 'YES'); Mapping=($p[3] -ceq 'YES'); Category=$p[4]}
    }
    return $rows
}
function Assert-FilmSnapshots($before,$after,$pairs) {
    if ($before.Count -ne $pairs.Count -or $after.Count -ne $pairs.Count -or $pairs.Count -lt 2) { throw 'Film 修正前後的銅層數不符。' }
    for ($i=0; $i -lt $pairs.Count; $i++) {
        $pair=$pairs[$i]; $a=$before[$i]; $b=$after[$i]
        $category='inner'; if ($pair.Layer -in @('TOP','BOTTOM')) { $category='outer' }
        if ($a.Layer -cne $pair.Layer -or $b.Layer -cne $pair.Layer -or
            $a.Film -cne $pair.Film -or $b.Film -cne $pair.Film -or
            $a.Category -cne $category -or $b.Category -cne $category -or !$b.Domain -or !$b.Mapping) {
            throw ('Film 修正前後與原流程對應不一致：' + $pair.Layer)
        }
    }
}
function ConvertTo-FilmMapping($rows) {
    $lines = @('# Verified actual copper films; no guessed names.')
    foreach ($row in $rows) {
        if ($row.Film -notmatch '^[\x20-\x7e]+$' -or $row.Film -match '[,#]' -or $row.Film -cne $row.Film.Trim()) {
            throw ('Film 名稱無法安全寫入本版 ASCII Mapping：' + $row.Film)
        }
        $category = switch -CaseSensitive ($row.Category) {
            'outer' { 'OUTER_COPPER_LAYERS' }
            'inner' { 'INNER_COPPER_LAYERS' }
            # v49: non-copper word read from the installed template by NonCopper.ps1.
            'mapped' {
                if ([string]$row.Token -cnotmatch '^[A-Z][A-Z0-9_]*_LAYERS$') { throw '非銅層 Mapping 類別格式不符。' }
                [string]$row.Token
            }
            default { throw '不支援的銅層 Mapping 類別。' }
        }
        $lines += ($row.Film + ', ' + $category)
    }
    return $lines
}
function Test-MappingDiagnosticRules {
    $head = '# layer' + "`tfilm`tipc_domain`texpected_mapping`tcategory`n"
    $a = $head + "TOP`tTOP`tNO`tNO`touter`nL2_GND`tL2`tNO`tYES`tinner`nL3_SIG`tL3`tYES`tNO`tinner`nBOTTOM`tBOTTOM`tYES`tYES`touter`n"
    $b = $a.Replace("`tNO`t","`tYES`t").Replace("`tNO`t","`tYES`t")
    $before=@(ConvertFrom-FilmSnapshot $a); $after=@(ConvertFrom-FilmSnapshot $b)
    $pairs=@($before | Select-Object Layer,Film)
    Assert-FilmSnapshots $before $after $pairs
    if ($before[0].Domain -or $before[0].Mapping -or $before[1].Domain -or !$before[1].Mapping -or
        !$before[2].Domain -or $before[2].Mapping -or !$before[3].Domain -or !$before[3].Mapping) { throw 'Film 旗標測試失敗。' }
    $cfg=@(ConvertTo-FilmMapping $before)
    if ($cfg.Count -ne 5 -or $cfg[1] -cne 'TOP, OUTER_COPPER_LAYERS' -or $cfg[2] -cne 'L2, INNER_COPPER_LAYERS') { throw 'Film 名稱 Mapping 測試失敗。' }
    foreach ($bad in @($a.Replace("L2_GND`tL2","L2_GND`tTOP"),$a.Replace('L2_GND','TOP'),$a.Replace('NO','MAYBE'),$a.Replace('inner','UNKNOWN'),$a.Replace('# layer','# wrong'))) {
        $rejected=$false; try { $null=ConvertFrom-FilmSnapshot $bad } catch { $rejected=$true }
        if (!$rejected) { throw 'Film 錯誤記錄未被拒絕。' }
    }
    $rejected=$false; try { Assert-FilmSnapshots $before $before $pairs } catch { $rejected=$true }
    if (!$rejected) { throw '修正未完成未被拒絕。' }
    foreach ($film in @('L2, INNER_COPPER_LAYERS','#TOP',"TOP`nBOTTOM",' 中文','TOP ')) {
        $rejected=$false
        try { $null=ConvertTo-FilmMapping @([pscustomobject]@{Film=$film;Category='outer'}) } catch { $rejected=$true }
        if (!$rejected) { throw '不安全 Mapping 名稱未被拒絕。' }
    }
}
function Assert-MappingExportHelp([string]$directory) {
    if ($script:mappingHelpChecked) {
        if ($script:mappingHelpError) { throw $script:mappingHelpError }
        return
    }
    $script:mappingHelpChecked=$true
    try {
        Test-MappingDiagnosticRules
        $r=Invoke-SiDirectProcess $script:exporter '-help' $directory 'mapping_help' 20
        $help=$r.Stdout + [Environment]::NewLine + $r.Stderr
        if ($r.ExitCode -ne 0 -or $help -notmatch '(?is)\[-x\]\s*Layer mapping configuration file' -or
            $help -notmatch '(?is)<Artwork Film Name>\s*,\s*<Layer mapping category>') { throw '所選匯出器未確認支援 -x Mapping，略過本次對照。' }
        $template=Join-Path $script:batch 'installed_LayerMappingCfg.txt'
        if (!(Test-Path -LiteralPath $template -PathType Leaf)) { throw '未取得所選安裝版本的 Mapping 範本。' }
        $text=[IO.File]::ReadAllText($template,[Text.Encoding]::Default)
        foreach ($category in @('OUTER_COPPER_LAYERS','INNER_COPPER_LAYERS')) {
            if ($text -notmatch ('(?m)\b' + $category + '\b')) { throw ('安裝範本未確認類別：' + $category) }
        }
        Note 'Film 對照規則自我檢查及本機匯出 -x 參數核對通過。'
    } catch { $script:mappingHelpError=$_.Exception.Message; throw }
}

# Translate all Editor report errors in one message; preserve candidate Film names.
function Get-FilmReportMessage([string]$report) {
    $issues=@()
    foreach ($line in ($report -split '\r?\n')) {
        if ($line -notmatch '^ERROR\t([^\t]+)\t(.*)$') { continue }
        $layer=$Matches[1]; $reason=$Matches[2]
        if ($reason -match '^Candidates: (.*)$') {
            $names=$Matches[1]
            if ($names -match '^(nil|\(\))$') { $reason='找不到對應銅層 Film' }
            else { $reason='有多張候選 Film：' + $names }
        } elseif ($reason -match '^Conflicting mapping: (.*)$') { $reason='IPC 銅層分類衝突：' + $Matches[1] }
        elseif ($reason -match '^Cannot rebuild Film: (.*)$') { $reason='無法修正工作副本 Film：' + $Matches[1] }
        $issues += ($layer + '：' + $reason)
    }
    if (!$issues.Count) { $issues=@('未取得完整銅層 Film 完成紀錄，請查看 layers.tsv。') }
    return ("銅層 Film 設定需修正：`r`n" + ($issues -join "`r`n") + "`r`n請建立缺少的 Film 或修正對應後重試；程式不會自動新增缺少的 Film。")
}
