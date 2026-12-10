# Runs on the user's Windows PowerShell before native Film queries.
function Test-SiParameterRules {
    $fixture=Join-Path $base 'test_data\films_sample.prm'
    $doc=Read-SiParameterXml $fixture
    $parameters=ConvertFrom-SiParameters $doc
    $layers=@('TOP','L2','L3','L4','L5','BOTTOM') | ForEach-Object { [pscustomobject]@{Name=$_;Polarity='POSITIVE'} }
    $rows=@(Get-PrmCopperFilms $parameters $layers)
    if ($parameters.Films.Count -ne 15 -or $rows.Count -ne 6 -or $rows[0].Film -cne 'TOP' -or $rows[5].Film -cne 'BOTTOM') { throw 'Film 實測範例解析測試失敗。' }
    $list=[IO.File]::ReadAllText((Join-Path $base 'test_data\films_sample.txt'),[Text.Encoding]::UTF8)
    Assert-PrmFilmList $parameters $list
    Assert-PrmFirstDirectProfile $parameters $rows '17.4S037'
    foreach ($badList in @($list.Replace('Silkscreen_TOP','MISSING'),($list+"`nTOP"))) {
        $rejected=$false;try { Assert-PrmFilmList $parameters $badList } catch { $rejected=$true }
        if (!$rejected) { throw 'Film 名單差異未被拒絕。' }
    }
    $mutations=@(
        {param($d) $n=$d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_class_type[class='PIN' and subclass='TOP']");[void]$n.ParentNode.RemoveChild($n)},
        {param($d) $n=$d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_class_type[class='VIA CLASS' and subclass='TOP']");[void]$n.ParentNode.RemoveChild($n)},
        {param($d) $n=$d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_class_type[class='ETCH']");$n.SelectSingleNode('subclass').InnerText='WRONG'},
        {param($d) $n=$d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']");[void]$n.ParentNode.AppendChild($n.CloneNode($true))},
        {param($d) $n=$d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_type/film_name");$n.InnerText='L2'},
        {param($d) $n=$d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_class_type[class='ETCH']");$copy=$n.CloneNode($true);$copy.SelectSingleNode('subclass').InnerText='L2';[void]$n.ParentNode.AppendChild($copy)},
        {param($d) $n=$d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_class_type[class='PIN' and subclass='TOP']");$copy=$n.CloneNode($true);$copy.SelectSingleNode('subclass').InnerText='L2';[void]$n.ParentNode.AppendChild($copy)},
        {param($d) $d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_type/film_negative").InnerText='true'},
        {param($d) $d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_block_type/mirror_code").InnerText='1'},
        {param($d) $d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_block_type/rotate_code").InnerText='90'},
        {param($d) $d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_block_type/offset").InnerText='1.00,0.00'},
        {param($d) $d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_type/ipc2581_layer_name").InnerText='DOCUMENTATION'},
        {param($d) $d.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_type/film_name").InnerText='TOP, BAD'}
    )
    foreach ($mutation in $mutations) {
        $copy=$doc.CloneNode($true); & $mutation $copy
        $rejected=$false;try { $p=ConvertFrom-SiParameters $copy;$null=@(Get-PrmCopperFilms $p $layers) } catch { $rejected=$true }
        if (!$rejected) { throw 'Film 缺漏／歧義／不支援設定未被拒絕。' }
    }
    # v46: native spelling changed in newer releases; the member identity must not.
    $expectedMembers=$parameters.Films | ConvertTo-Json -Depth 7 -Compress
    foreach ($mode in @('allegro_class','mixed')) {
        $copy=$doc.CloneNode($true);$index=0
        foreach ($n in @($copy.SelectNodes('//art_class_type/class'))) {
            if ($mode -eq 'allegro_class' -or ($index % 2) -eq 0) {
                $alias=$copy.CreateElement('allegro_class');$alias.InnerText=$n.InnerText
                [void]$n.ParentNode.ReplaceChild($alias,$n)
            }
            $index++
        }
        $before=$copy.OuterXml
        $p=ConvertFrom-SiParameters $copy
        $f=@(Get-PrmCopperFilms $p $layers)
        if (($p.Films | ConvertTo-Json -Depth 7 -Compress) -cne $expectedMembers -or $f.Count -ne 6 -or $copy.OuterXml -cne $before) { throw 'class／allegro_class 相容性或唯讀解析測試失敗。' }
    }
    foreach ($mode in @('missing','duplicate_class','duplicate_alias','both_same','both_conflicting','nested_class','nested_alias')) {
        $copy=$doc.CloneNode($true)
        $n=$copy.SelectSingleNode('//art_class_type/class');$parent=$n.ParentNode
        if ($mode -eq 'missing') { [void]$parent.RemoveChild($n) }
        elseif ($mode -eq 'duplicate_class') { [void]$parent.AppendChild($n.CloneNode($true)) }
        elseif ($mode -eq 'nested_class') { [void]$n.AppendChild($copy.CreateElement('unexpected')) }
        else {
            $alias=$copy.CreateElement('allegro_class');$alias.InnerText=$n.InnerText
            if ($mode -eq 'both_conflicting') { $alias.InnerText='CONFLICT' }
            [void]$parent.AppendChild($alias)
            if ($mode -in @('duplicate_alias','nested_alias')) {
                [void]$parent.RemoveChild($n)
                if ($mode -eq 'duplicate_alias') { [void]$parent.AppendChild($alias.CloneNode($true)) }
                else { [void]$alias.AppendChild($copy.CreateElement('unexpected')) }
            }
        }
        $rejected=$false;try { $null=ConvertFrom-SiParameters $copy } catch { $rejected=$true }
        if (!$rejected) { throw ('歧義 class 欄位未被拒絕：' + $mode) }
    }
    # V47: a whole opaque mask or a new source file is not a release gate.
    $copy=$doc.CloneNode($true)
    $copy.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_type/film_mask").InnerText='0'
    $p=ConvertFrom-SiParameters $copy;$f=@(Get-PrmCopperFilms $p $layers)
    Assert-PrmFirstDirectProfile $p $f '17.4S036'
    foreach ($version in @('17.4','24.1','25.1')) {
        $p=$parameters | ConvertTo-Json -Depth 9 | ConvertFrom-Json
        $p.ParameterVersion=$version
        Assert-SiDirectRelease $version
        Assert-PrmFirstDirectProfile $p $rows ($version+'S001')
    }
    foreach ($build in @('17.2S083','99.1S001','17.4S037junk','24.1S010','25.1S060')) {
        $rejected=$false;try { Assert-PrmFirstDirectProfile $parameters $rows $build } catch { $rejected=$true }
        if (!$rejected) { throw '不支援或不一致的查詢版本未被拒絕。' }
    }
    # Film names and copper names need not match; do not guess L2 from a layer index.
    $copy=$doc.CloneNode($true)
    $copy.SelectSingleNode("//artwork_film[art_film_type/film_name='L2']/art_film_type/film_name").InnerText='POWER_FILM'
    foreach ($n in $copy.SelectNodes("//art_class_type[subclass='L2']/subclass")) { $n.InnerText='L2_PWR_GND' }
    $other=@('TOP','L2_PWR_GND','L3','L4','L5','BOTTOM') | ForEach-Object { [pscustomobject]@{Name=$_;Polarity='POSITIVE'} }
    $p=ConvertFrom-SiParameters $copy;$f=@(Get-PrmCopperFilms $p $other)
    if ($f[1].Layer -cne 'L2_PWR_GND' -or $f[1].Film -cne 'POWER_FILM') { throw 'Film 名稱與銅層不同的對照測試失敗。' }
    # The real 14-layer board exposed v41's overly early fill/pad option rejection.
    $doc14=Read-SiParameterXml (Join-Path $base 'test_data\films_14layer.prm')
    $before14=$doc14.OuterXml
    $p14=ConvertFrom-SiParameters $doc14
    $names14=@('TOP','L2_GND','L3_SIG1','L4_GND','L5_SIG2','L6_PWR','L7_PWR','L8_PWR','L9_PWR','L10_SIG3','L11_GND','L12_SIG4','L13_GND','BOTTOM')
    $layers14=@($names14 | ForEach-Object { [pscustomobject]@{Name=$_;Polarity='POSITIVE'} })
    $expected14=@('TOP','L2','L3','L4','L5','L6','L7','L8','L9','L10','L11','L12','L13','BOTTOM')
    Assert-PrmFilmList $p14 ([IO.File]::ReadAllText((Join-Path $base 'test_data\films_14layer.txt'),[Text.Encoding]::UTF8))
    $f14=@(Get-PrmCopperFilms $p14 $layers14)
    if ($p14.Films.Count -ne 28 -or $f14.Count -ne 14) { throw '14 層實測 Film 解析不符。' }
    for ($i=0;$i -lt 14;$i++) {
        if ($f14[$i].Layer -cne $names14[$i] -or $f14[$i].Film -cne $expected14[$i]) { throw '14 層實測 Film 對應不符。' }
        $original=@($p14.Films | Where-Object { $_.Name -ceq $f14[$i].Film })[0]
        foreach ($field in @('full_contact','fill_out_shapes','flash_unconnect_pads')) {
            if ($f14[$i].RecordedPlotOptions.$field -cne $original.Block.$field) { throw 'Film 原始選項紀錄不符。' }
        }
    }
    if (@($f14 | Where-Object { $_.RecordedPlotOptions.fill_out_shapes -ceq 'false' }).Count -ne 12 -or
        @($f14 | Where-Object { $_.RecordedPlotOptions.flash_unconnect_pads -ceq 'false' }).Count -ne 6 -or
        $doc14.OuterXml -cne $before14) { throw '14 層 Film 原設定被改動或未正確保留。' }
    Assert-PrmFirstDirectProfile $p14 $f14 '17.4S037'
    # All eight combinations only change recorded values, never eligibility/mapping.
    # This exercises our gate, not the native exporter's rendered geometry.
    foreach ($contact in @('false','true')) {
        foreach ($fill in @('false','true')) {
            foreach ($flash in @('false','true')) {
                $copy=$doc.CloneNode($true)
                $values=[ordered]@{full_contact=$contact;fill_out_shapes=$fill;flash_unconnect_pads=$flash}
                foreach ($field in $values.Keys) {
                    $copy.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_block_type/"+$field).InnerText=$values[$field]
                }
                $before=$copy.OuterXml
                $p=ConvertFrom-SiParameters $copy;$f=@(Get-PrmCopperFilms $p $layers)
                Assert-PrmFirstDirectProfile $p $f '17.4S037'
                if ($f.Count -ne 6 -or $copy.OuterXml -cne $before) { throw '選項差異改動原參數或銅層。' }
                for ($i=0;$i -lt 6;$i++) {
                    if ($f[$i].Film -cne $rows[$i].Film -or $f[$i].Layer -cne $rows[$i].Layer) { throw '選項差異改變 Film 對應。' }
                }
                foreach ($field in $values.Keys) {
                    if ($f[0].RecordedPlotOptions.$field -cne $values[$field]) { throw '原始選項未記錄。' }
                }
            }
        }
    }
    # Do not reinterpret booleans or infer checkbox polarity from raw scalar text.
    foreach ($field in @('full_contact','fill_out_shapes','flash_unconnect_pads')) {
        foreach ($value in @('','FALSE','0','1','unknown')) {
            $copy=$doc.CloneNode($true)
            $copy.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_block_type/"+$field).InnerText=$value
            $p=ConvertFrom-SiParameters $copy;$f=@(Get-PrmCopperFilms $p $layers)
            Assert-PrmFirstDirectProfile $p $f '17.4S037'
            if ($f[0].RecordedPlotOptions.$field -cne $value) { throw '原始 scalar 選項被重新解讀。' }
        }
        foreach ($mode in @('missing','duplicate','nested')) {
            $copy=$doc.CloneNode($true)
            $n=$copy.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_block_type/"+$field)
            if ($mode -eq 'missing') { [void]$n.ParentNode.RemoveChild($n) }
            elseif ($mode -eq 'duplicate') { [void]$n.ParentNode.AppendChild($n.CloneNode($true)) }
            else { [void]$n.AppendChild($copy.CreateElement('unexpected')) }
            $rejected=$false;try { $null=ConvertFrom-SiParameters $copy } catch { $rejected=$true }
            if (!$rejected) { throw 'Film 參數缺漏／重複／非 scalar 未被拒絕。' }
        }
    }
    # v49.6: an unticked "Vector based pad behavior" is accepted.
    $copy=$doc.CloneNode($true)
    $copy.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_block_type/vector_based").InnerText='0'
    try { $p=ConvertFrom-SiParameters $copy;$null=@(Get-PrmCopperFilms $p $layers) } catch { throw ('vector_based=0 未被接受：' + $_.Exception.Message) }
    foreach ($field in @('block_negative','draw_pad','aper_rot','vector_based','draw_holes')) {
        $copy=$doc.CloneNode($true)
        $copy.SelectSingleNode("//artwork_film[art_film_type/film_name='TOP']/art_film_block_type/"+$field).InnerText='unsupported'
        $rejected=$false;try { $p=ConvertFrom-SiParameters $copy;$null=@(Get-PrmCopperFilms $p $layers) } catch { $rejected=$true }
        if (!$rejected) { throw '其他未驗證的 Film 設定被意外放行。' }
    }
}
