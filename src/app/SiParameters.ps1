# v43: read native parameter XML; never modify the BRD or infer Film names.
function Read-SiParameterXml([string]$path) {
    if ((Get-Item -LiteralPath $path).Length -gt 64MB) { throw 'Film 參數檔超過 64 MB，回原流程檢查。' }
    $settings=New-Object Xml.XmlReaderSettings
    $settings.DtdProcessing='Prohibit'; $settings.XmlResolver=$null
    $settings.MaxCharactersInDocument=67108864
    $reader=[Xml.XmlReader]::Create($path,$settings)
    try {
        $doc=New-Object Xml.XmlDocument; $doc.XmlResolver=$null; $doc.Load($reader)
        return ,$doc
    } finally { $reader.Dispose() }
}
function Get-PrmValue($node,[string]$name) {
    $items=$node.SelectNodes($name)
    if ($items.Count -ne 1 -or $items[0].SelectNodes('*').Count -ne 0) { throw ('Film 欄位缺漏或重複：' + $name) }
    return [string]$items[0].InnerText
}
# Both names are native scalar class fields. Ambiguous pairs remain invalid.
function Get-PrmClass($node) {
    $items=$node.SelectNodes('class | allegro_class')
    if ($items.Count -ne 1 -or $items[0].SelectNodes('*').Count -ne 0) { throw 'Film class／allegro_class 欄位缺漏、重複或非單值。' }
    return [string]$items[0].InnerText
}
function ConvertFrom-SiParameters($doc) {
    if ($doc.DocumentElement.Name -cne 'CadenceAllegroParameter' -or $doc.DocumentElement.NamespaceURI -ne '') { throw '未識別的 Cadence 參數 XML 格式。' }
    $heads=$doc.SelectNodes('/CadenceAllegroParameter/parameter_header')
    if ($heads.Count -ne 1) { throw '參數版本標頭缺漏。' }
    $version=Get-PrmValue $heads[0] 'version'
    if ($version -notmatch '^\d+\.\d+$') { throw '參數版本格式不符。' }
    $films=@();$names=@{}
    foreach ($node in $doc.SelectNodes('/CadenceAllegroParameter/artwork_film')) {
        $types=$node.SelectNodes('art_film_type');$blocks=$node.SelectNodes('art_film_block_type')
        if ($types.Count -ne 1 -or $blocks.Count -ne 1) { throw 'Film 型別或 block 設定不唯一。' }
        $name=Get-PrmValue $types[0] 'film_name'
        if ([string]::IsNullOrWhiteSpace($name) -or $name -cne $name.Trim() -or $name -match '[\r\n\t]' -or $names.ContainsKey($name)) { throw 'Film 名稱空白、重複或格式不符。' }
        $names[$name]=$true
        $members=@();$seen=@{}
        foreach ($member in $node.SelectNodes('art_class_type')) {
            $class=Get-PrmClass $member;$subclass=Get-PrmValue $member 'subclass'
            if ([string]::IsNullOrWhiteSpace($class) -or [string]::IsNullOrWhiteSpace($subclass) -or $class -match '[/\r\n\t]' -or $subclass -match '[\r\n\t]') { throw ('Film 成員格式不符：' + $name) }
            $key=$class+'/'+$subclass
            if ($seen.ContainsKey($key)) { throw ('Film 成員重複：' + $name + ' / ' + $key) }
            $seen[$key]=$true;$members += $key
        }
        if (!$members.Count) { throw ('Film 沒有成員：' + $name) }
        $block=[ordered]@{}
        foreach ($field in @('mirror_code','rotate_code','offset','block_negative','draw_pad','flash_unconnect_pads','full_contact','aper_rot','fill_out_shapes','vector_based','draw_holes')) {
            $block[$field]=Get-PrmValue $blocks[0] $field
        }
        $films += [pscustomobject]@{
            Name=$name; Members=$members; Negative=(Get-PrmValue $types[0] 'film_negative')
            RawMask=(Get-PrmValue $types[0] 'film_mask'); IpcLayerName=(Get-PrmValue $types[0] 'ipc2581_layer_name')
            Sequence=(Get-PrmValue $types[0] 'sequence'); Block=[pscustomobject]$block
        }
    }
    if (!$films.Count) { throw '參數檔沒有 artwork_film，不能判定 Film 完整性。' }
    return [pscustomobject]@{ParameterVersion=$version;Films=$films}
}
# v49.7: Film plotting options. The original flow rebuilds Films with every option copied
# unchanged (ovRepair), so both flows always export with identical option values; checking
# them here only blocked the faster path. Options that only shape Gerber plotting are accepted
# with any known value. Plot mode stays Positive only (negative planes change layer polarity
# in IPC-2581 and stay on the original flow). Unknown values still fall back.
function Get-FilmOptionIssue($film) {
    if ($film.Negative -cne 'false' -or $film.Block.block_negative -cne 'false') { return ('Plot mode 為 Negative（負片）') }
    $allowed = [ordered]@{
        mirror_code=@('0','1'); rotate_code=@('0','90','180','270')
        draw_pad=@('false','true'); aper_rot=@('false','true'); vector_based=@('0','1'); draw_holes=@('0','1')
    }
    foreach ($field in $allowed.Keys) {
        if ([string]$film.Block.$field -cnotin $allowed[$field]) { return ($field + '=' + $film.Block.$field) }
    }
    if ([string]$film.Block.offset -notmatch '^\s*[+-]?\d+(?:\.\d+)?\s*,\s*[+-]?\d+(?:\.\d+)?\s*$') { return ('offset=' + $film.Block.offset) }
    return $null
}
function Assert-PrmFilmList($parameters,[string]$text) {
    $list=@($text.TrimStart([char]0xFEFF) -split '\r?\n' | Where-Object { $_ -ne '' })
    $expected=@($parameters.Films | ForEach-Object { $_.Name })
    if ($list.Count -ne $expected.Count -or @(Compare-Object $expected $list -CaseSensitive).Count -ne 0 -or @($list | Select-Object -Unique).Count -ne $list.Count) {
        throw 'techfile Film 名單與 artwork -l 不一致。'
    }
}
function Get-PrmCopperFilms($parameters,$layers) {
    $rows=@()
    if ($layers.Count -lt 2) { throw '獨立銅層資料缺漏。' }
    $issues=@()
    foreach ($layer in $layers) {
        $matches=@($parameters.Films | Where-Object { @($_.Members | Where-Object { $_ -imatch '^ETCH/' }).Count -eq 1 -and $_.Members -icontains ('ETCH/'+$layer.Name) })
        if ($matches.Count -eq 0) { $issues += ($layer.Name + '：找不到對應銅層 Film') }
        elseif ($matches.Count -gt 1) { $issues += ($layer.Name + '：有多張候選 Film（' + (($matches | ForEach-Object { $_.Name }) -join '、') + '）') }
    }
    if ($issues.Count) { throw ("銅層 Film 設定需修正：`r`n" + ($issues -join "`r`n") + "`r`n請建立缺少的 Film 或修正重複對應後重試；程式不會自動新增缺少的 Film。") }
    foreach ($layer in $layers) {
        $candidates=@($parameters.Films | Where-Object { @($_.Members | Where-Object { $_ -imatch '^ETCH/' }).Count -eq 1 -and $_.Members -icontains ('ETCH/'+$layer.Name) })
        if ($candidates.Count -ne 1) { throw ('銅層找不到唯一的 Film：' + $layer.Name) }
        $film=$candidates[0]
        foreach ($class in @('PIN','VIA CLASS')) {
            if ($film.Members -inotcontains ($class+'/'+$layer.Name)) { throw ('Film 缺少 ' + $class + '/' + $layer.Name + '：' + $film.Name) }
        }
        foreach ($other in $layers) {
            if ($other.Name -ine $layer.Name -and ($film.Members -icontains ('PIN/'+$other.Name) -or $film.Members -icontains ('VIA CLASS/'+$other.Name))) { throw ('Film 混入其他銅層 PAD／VIA：' + $film.Name) }
        }
        # Keep the established positive, untransformed scope and unrelated checks.
        if ($layer.Polarity -cne 'POSITIVE' -or $film.Negative -cne 'false') { throw ('免開 SI 目前只支援正片銅層／Film：' + $film.Name) }
        $issue=Get-FilmOptionIssue $film
        if ($issue) { throw ('Film 設定尚未納入本版免開 SI：' + $film.Name + ' / ' + $issue) }
        if ($film.IpcLayerName -ne '') { throw ('Film 已有 IPC 分類文字，先由原流程確認：' + $film.Name) }
        # Record raw values only. Do not infer GUI checkbox semantics, alter source
        # settings or use these three fields to require an Editor reference run.
        $plotOptions=$film.Block | Select-Object full_contact,fill_out_shapes,flash_unconnect_pads
        $category='inner';if ($layer.Name -in @('TOP','BOTTOM')) { $category='outer' }
        $rows += [pscustomobject]@{Layer=$layer.Name;Film=$film.Name;Category=$category;RawMask=$film.RawMask;RecordedPlotOptions=$plotOptions}
    }
    $null=@(ConvertTo-FilmMapping $rows)
    return $rows
}
function Assert-SiDirectRelease([string]$release) {
    if ($release -notin @('17.4','24.1','25.1')) {
        throw '本版執行 17.2 或未支援版本時保留原 SI 流程；17.2S083 尚未確認 -x Mapping 介面。'
    }
}
function Assert-PrmFirstDirectProfile($parameters,$films,[string]$build) {
    # Eligibility comes from current native members + independent copper + XML,
    # not an exact source-file certificate or an undecoded whole Film mask.
    $m=[regex]::Match($build,'^(17\.4|24\.1|25\.1)S[0-9]+$')
    if (!$m.Success) { throw '免開 SI 尚未支援此工具版本。' }
    Assert-SiDirectRelease $m.Groups[1].Value
    if ($parameters.ParameterVersion -cne $m.Groups[1].Value -or @($films).Count -lt 2) {
        throw 'Film 參數版本與實際查詢工具不一致，或銅層對應不足。'
    }
}
function Assert-PrmSourceLog([string]$text,[string]$directory) {
    $m=[regex]::Matches($text,'(?im)^\s*Layout Name\s*:\s*(.+?)\s*$')
    if ($m.Count -ne 1) { throw 'techfile 未確認唯一來源檔。' }
    $path=$m[0].Groups[1].Value.Trim().Trim('"').Replace('/','\')
    if (![IO.Path]::IsPathRooted($path)) { $path=Join-Path $directory $path }
    if (![string]::Equals([IO.Path]::GetFullPath($path),[IO.Path]::GetFullPath((JobPath 'source.brd')),[StringComparison]::OrdinalIgnoreCase)) { throw 'techfile 來源不是本張 SI 工作副本。' }
}
function Get-SiNativeToolBuild([string]$exe,[string]$directory,[string]$label) {
    if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw ('缺少所選版本工具：' + $label) }
    $r=Invoke-SiDirectProcess $exe '-version' $directory ($label+'_version') 20
    $m=[regex]::Matches(($r.Stdout+' '+$r.Stderr),'(?i)\b'+[regex]::Escape($label)+'\s+(\d+\.\d+)-?(S\d+)\b')
    if ($r.ExitCode -ne 0 -or $m.Count -ne 1 -or $m[0].Groups[1].Value -cne $script:runRelease) { throw ('未確認工具屬於所選 release：' + $label) }
    return ($m[0].Groups[1].Value+$m[0].Groups[2].Value.ToUpperInvariant())
}
function Read-SiNativeFilms([string]$directory,$layers) {
    if (!$script:siParameterRulesReady) { Test-SiParameterRules; $script:siParameterRulesReady=$true; Note 'Film 參數解析器自我檢查通過。' }
    $bin=[IO.Path]::GetDirectoryName($script:editor)
    $techfile=Join-Path $bin 'techfile.exe'; $artwork=Join-Path $bin 'artwork.exe'
    $techBuild=Get-SiNativeToolBuild $techfile $directory 'techfile'
    $artBuild=Get-SiNativeToolBuild $artwork $directory 'artwork'
    if ($techBuild -cne $artBuild) { throw 'techfile 與 artwork 修訂版本不同。' }
    $r=Invoke-SiDirectProcess $techfile '-help' $directory 'techfile_help' 20
    if ($r.ExitCode -ne 0 -or ($r.Stdout+$r.Stderr) -notmatch '(?is)techfile\s+-wp\s+\[') { throw 'techfile help 未確認參數匯出語法。' }
    $r=Invoke-SiDirectProcess $artwork '-help' $directory 'artwork_help' 20
    if ($r.ExitCode -ne 0 -or ($r.Stdout+$r.Stderr) -notmatch '(?is)artwork\s+-l\s+<design>') { throw 'artwork help 未確認只列出 Film 的語法。' }
    $r=Invoke-SiDirectProcess $techfile '-w -p ..\source.brd board_params.prm' $directory 'techfile_params' 120
    if ($r.ExitCode -ne 0) { throw ('techfile 查詢失敗，結束碼：' + $r.ExitCode) }
    $log=[IO.File]::ReadAllText((Join-Path $directory 'param_write.log'),[Text.Encoding]::Default)
    Assert-PrmSourceLog $log $directory
    if ((Get-SiExportBuild $log) -cne $techBuild) { throw 'techfile 實際讀檔紀錄與工具版本不同。' }
    $parameters=ConvertFrom-SiParameters (Read-SiParameterXml (Join-Path $directory 'board_params.prm'))
    # Retain the parsed evidence even when a subsequent eligibility check fails.
    $result=[pscustomobject]@{Build=$techBuild;Parameters=$parameters;CopperFilms=@();DomainInterpretation='Raw mask retained; bits not decoded';Validation='pending'}
    $result | ConvertTo-Json -Depth 9 | Set-Content -LiteralPath (Join-Path $directory 'film_parameters.json') -Encoding UTF8
    $r=Invoke-SiDirectProcess $artwork '-l ..\source.brd' $directory 'artwork_films' 120
    if ($r.ExitCode -ne 0) { throw 'artwork Film 名單查詢失敗。' }
    Assert-PrmFilmList $parameters $r.Stdout
    $films=@(Get-PrmCopperFilms $parameters $layers)
    $result.CopperFilms=$films;$result.Validation='members verified; export eligibility checked separately'
    $result | ConvertTo-Json -Depth 9 | Set-Content -LiteralPath (Join-Path $directory 'film_parameters.json') -Encoding UTF8
    Note ('免開檔讀取 {0} 張 Film；已對上 {1} 個銅層及其 ETCH／PIN／VIA 成員。' -f $parameters.Films.Count,$films.Count)
    Note 'Film 的 Full contact／Shape fill／未連接 PAD 選項保留原值，僅記錄，不作為免開 SI 的阻擋條件。'
    return $result
}
