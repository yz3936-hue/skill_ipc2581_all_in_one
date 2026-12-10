# v49: SolderMask / PasteMask / Silkscreen Films.
# Films are identified only from their native members (and, when several Films share the
# same subclass, from the Film name). Category words are taken from the installed Mapping
# template, never guessed. Problems here are reported as warnings; they never change or stop
# the copper overlay, except that the no-SI-open path falls back to the original flow.
$script:nonCopperEnabled = $true
$script:nonCopperRulesReady = $false
$script:nonCopperTypes = [ordered]@{
    SOLDERMASK = [pscustomobject]@{ Label='SolderMask'; Functions=@('SOLDERMASK'); Hint='(?i)solder|^sm'; Exclude=$null; Template='SOLDER_?MASK' }
    PASTEMASK  = [pscustomobject]@{ Label='PasteMask';  Functions=@('PASTEMASK','SOLDERPASTE'); Hint='(?i)paste|^pm|^sp'; Exclude=$null; Template='PASTE' }
    SILKSCREEN = [pscustomobject]@{ Label='Silkscreen'; Functions=@('SILKSCREEN','LEGEND'); Hint='(?i)silk|legend|^ss'; Exclude='(?i)^(comp|com|asm|assy)'; Template='SILK|LEGEND' }
}
function Get-NonCopperSlots {
    $slots = @()
    foreach ($type in $script:nonCopperTypes.Keys) {
        foreach ($side in @('TOP','BOTTOM')) {
            $info = $script:nonCopperTypes[$type]
            $slots += [pscustomobject]@{ Type=$type; Side=$side; Subclass=($type + '_' + $side); Label=($info.Label + ' ' + $side) }
        }
    }
    return $slots
}
# $films: objects with Name and Members ("CLASS/SUBCLASS").
function Get-NonCopperFilms($films) {
    $selected = @(); $notes = @()
    foreach ($slot in (Get-NonCopperSlots)) {
        $info = $script:nonCopperTypes[$slot.Type]
        $candidates = @($films | Where-Object {
            $members = @($_.Members)
            @($members | Where-Object { $_ -imatch '^ETCH/' }).Count -eq 0 -and
            @($members | Where-Object { $parts = @([string]$_ -split '/',2); $parts.Count -eq 2 -and $parts[1] -ieq $slot.Subclass }).Count -gt 0
        })
        if ($info.Exclude) {
            $excluded = @($candidates | Where-Object { [string]$_.Name -match $info.Exclude })
            $candidates = @($candidates | Where-Object { [string]$_.Name -notmatch $info.Exclude })
            if (!$candidates.Count -and $excluded.Count) {
                $notes += ($slot.Label + '：只找到 ' + (($excluded | ForEach-Object { $_.Name }) -join '、') + '，不視為絲印底片，未納入。')
            }
        }
        if ($candidates.Count -gt 1) {
            $named = @($candidates | Where-Object { [string]$_.Name -match $info.Hint })
            if ($named.Count -ge 1) { $candidates = $named }
        }
        if ($candidates.Count -eq 1) {
            $selected += [pscustomobject]@{ Type=$slot.Type; Side=$slot.Side; Label=$slot.Label; Film=[string]$candidates[0].Name }
        } elseif ($candidates.Count -gt 1) {
            $notes += ($slot.Label + '：有多張候選 Film（' + (($candidates | ForEach-Object { $_.Name }) -join '、') + '），無法唯一判定，未納入。')
        }
    }
    # One Film cannot stand for two different slots.
    $counts = @{}
    foreach ($row in $selected) { $counts[$row.Film] = 1 + [int]$counts[$row.Film] }
    $shared = @($selected | Where-Object { $counts[$_.Film] -gt 1 })
    if ($shared.Count) {
        foreach ($row in $shared) { $notes += ($row.Label + '：Film ' + $row.Film + ' 同時含有多種非銅層，無法唯一判定，未納入。') }
        $selected = @($selected | Where-Object { $counts[$_.Film] -eq 1 })
    }
    return [pscustomobject]@{ Selected=$selected; Notes=$notes }
}
# films_all.tsv written by ovDumpFilms in the SI working copy.
function ConvertFrom-FilmDump([string]$text) {
    $lines = @($text.TrimStart([char]0xFEFF) -split '\r?\n' | Where-Object { $_ -ne '' })
    if (!$lines.Count -or $lines[0] -cne ('# film' + "`t" + 'domains' + "`t" + 'ipc2581' + "`t" + 'members')) { throw 'Film 清單標頭不符。' }
    $films = @(); $names = @{}
    foreach ($line in @($lines | Select-Object -Skip 1)) {
        $p = $line.Split([char]9)
        if ($p.Length -ne 4 -or [string]::IsNullOrWhiteSpace($p[0]) -or $names.ContainsKey($p[0])) { throw 'Film 清單格式不符或名稱重複。' }
        $names[$p[0]] = $true
        $films += [pscustomobject]@{
            Name=$p[0]
            Domains=@($p[1].Split([char]',') | Where-Object { $_ -ne '' })
            Ipc=@($p[2].Split([char]',') | Where-Object { $_ -ne '' })
            Members=@($p[3].Split([char]'|') | Where-Object { $_ -ne '' })
        }
    }
    return $films
}
# Exact category words, read from the selected installation's template.
function Get-NonCopperCategories([string]$text) {
    $tokens = @([regex]::Matches($text,'\b[A-Z][A-Z0-9_]*_LAYERS\b') | ForEach-Object { $_.Value } | Select-Object -Unique)
    $result = @{}
    foreach ($type in $script:nonCopperTypes.Keys) {
        $pattern = $script:nonCopperTypes[$type].Template
        $hits = @($tokens | Where-Object { $_ -cmatch $pattern -and ($type -eq 'PASTEMASK' -or $_ -cnotmatch 'PASTE') })
        if ($hits.Count -eq 1) { $result[$type] = $hits[0] }
    }
    return $result
}
# Same conservative Film block scope as the copper Films of the no-SI-open path.
function Get-NonCopperBlockIssue($film) {
    if ($film.Negative -cne 'false') { return ($film.Name + ' 為負片') }
    $required = [ordered]@{mirror_code='0';rotate_code='0';block_negative='false';draw_pad='false';aper_rot='false';draw_holes='0'}
    foreach ($field in $required.Keys) {
        if ($film.Block.$field -cne $required[$field]) { return ($film.Name + ' / ' + $field + '=' + $film.Block.$field) }
    }
    if ($film.Block.vector_based -cnotin @('0','1')) { return ($film.Name + ' / vector_based=' + $film.Block.vector_based) }
    if ($film.Block.offset -notmatch '^\s*[+-]?0(?:\.0+)?\s*,\s*[+-]?0(?:\.0+)?\s*$') { return ($film.Name + ' / offset=' + $film.Block.offset) }
    if ($film.IpcLayerName -ne '') { return ($film.Name + ' 已有 IPC 分類文字') }
    return $null
}
# No-SI-open path: extra -x Mapping rows. Throws to fall back to the original flow.
function Get-DirectNonCopperRows($parameters) {
    $script:nonCopperPlan = $null
    if (!$script:nonCopperEnabled) { return @() }
    $plan = Get-NonCopperFilms $parameters.Films
    if (!$plan.Selected.Count) {
        $script:nonCopperPlan = [pscustomobject]@{ Source='免開 SI（原生 Film 參數）'; Mapped=$true; Selected=@(); Notes=$plan.Notes }
        return @()
    }
    foreach ($row in $plan.Selected) {
        $film = @($parameters.Films | Where-Object { $_.Name -ceq $row.Film })[0]
        $issue = Get-NonCopperBlockIssue $film
        if ($issue) { throw ('非銅層 Film 設定尚未納入本版免開 SI：' + $issue) }
    }
    $template = Join-Path $script:batch 'installed_LayerMappingCfg.txt'
    if (!(Test-Path -LiteralPath $template -PathType Leaf)) { throw '未取得所選安裝版本的 Mapping 範本，非銅層改用原流程。' }
    $categories = Get-NonCopperCategories ([IO.File]::ReadAllText($template,[Text.Encoding]::Default))
    $rows = @()
    foreach ($row in $plan.Selected) {
        if (!$categories.ContainsKey($row.Type)) { throw ('安裝範本未確認 ' + $script:nonCopperTypes[$row.Type].Label + ' 的 Mapping 類別，改用原流程。') }
        $rows += [pscustomobject]@{ Layer=$row.Label; Film=$row.Film; Category='mapped'; Token=$categories[$row.Type] }
    }
    $script:nonCopperPlan = [pscustomobject]@{ Source='免開 SI（原生 Film 參數）'; Mapped=$true; Selected=$plan.Selected; Notes=$plan.Notes; Categories=$categories }
    return $rows
}
# Original path: Films recorded by the Editor in the SI working copy.
function Read-EditorNonCopperPlan {
    $script:nonCopperPlan = $null
    if (!$script:nonCopperEnabled) { return }
    try {
        $path = JobPath 'films_all.tsv'
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { Note '非銅層：未取得 SI 的 Film 清單，本張只核對銅層。'; return }
        $films = @(ConvertFrom-FilmDump ([IO.File]::ReadAllText($path,[Text.Encoding]::Default)))
        $plan = Get-NonCopperFilms $films
        $script:nonCopperPlan = [pscustomobject]@{ Source='SI 工作副本 Film 設定'; Mapped=$false; Selected=$plan.Selected; Notes=$plan.Notes; Films=$films }
    } catch { Note ('非銅層：讀取 Film 清單失敗，本張只核對銅層：' + $_.Exception.Message) }
}
# One row per selected Film: OK / EMPTY / MISMATCH / MISSING / AMBIGUOUS / UNKNOWN.
function Test-NonCopperXml($selected,$facts,$features) {
    $rows = @()
    $layers = @(); if ($facts) { $layers = @($facts.Layers) }
    foreach ($sel in @($selected)) {
        $expected = $script:nonCopperTypes[$sel.Type].Functions
        $row = [ordered]@{ Label=$sel.Label; Film=$sel.Film; Status=''; XmlLayer=''; XmlFunction=''; Detail='' }
        if (!$facts) {
            $row.Status = 'UNKNOWN'; $row.Detail = '無法讀取 XML 層定義'
            $rows += [pscustomobject]$row; continue
        }
        $byName = @($layers | Where-Object { [string]$_.Name -ieq $sel.Film })
        $candidates = $byName
        if ($byName.Count -ne 1) {
            $candidates = @($layers | Where-Object { $expected -contains ([string]$_.Function).ToUpperInvariant() -and [string]$_.Side -ieq $sel.Side })
        }
        if ($candidates.Count -eq 1) {
            $x = $candidates[0]
            $row.XmlLayer = [string]$x.Name; $row.XmlFunction = [string]$x.Function
            if ($expected -notcontains ([string]$x.Function).ToUpperInvariant()) {
                $row.Status = 'MISMATCH'; $row.Detail = ('XML 類別為 ' + $x.Function + '，應為 ' + $expected[0])
            } elseif (!$features.ContainsKey([string]$x.Name)) {
                $row.Status = 'EMPTY'; $row.Detail = 'XML 有此層但沒有圖形'
            } else { $row.Status = 'OK' }
        } elseif ($candidates.Count -eq 0) {
            $row.Status = 'MISSING'; $row.Detail = ('XML 找不到 ' + $sel.Side + ' 面 ' + $expected[0] + ' 層')
            $others = @($layers | Where-Object { [string]$_.Side -ieq $sel.Side -and ([string]$_.Function).ToUpperInvariant() -in @('SOLDERMASK','PASTEMASK','SOLDERPASTE','SILKSCREEN','LEGEND') })
            if ($others.Count) { $row.Detail += '（同面非銅層：' + (($others | ForEach-Object { $_.Name + '=' + $_.Function }) -join '、') + '）' }
        } else {
            $row.Status = 'AMBIGUOUS'; $row.Detail = ('XML 有多個候選層：' + (($candidates | ForEach-Object { $_.Name }) -join '、'))
        }
        $rows += [pscustomobject]$row
    }
    return $rows
}
# No-SI-open path only: explicitly mapped Films must come out with the right category.
function Assert-DirectNonCopperXml($facts,$features) {
    if (!$script:nonCopperPlan -or !@($script:nonCopperPlan.Selected).Count) { return }
    $bad = @(Test-NonCopperXml $script:nonCopperPlan.Selected $facts $features | Where-Object { $_.Status -in @('MISMATCH','MISSING','AMBIGUOUS','UNKNOWN') })
    if ($bad.Count) { throw ('免開 SI 非銅層 XML 核對未通過：' + (($bad | ForEach-Object { $_.Label + ' ' + $_.Detail }) -join '；')) }
}
# v49.6: original flow (17.4／24.1／25.1) also exports through a Mapping file, so the
# non-copper categories no longer depend on the SI's own IPC2581 Layer Mapping ticks.
# Copper rows come from the Editor's corrected Film snapshot (film_after.tsv). Any problem
# keeps the earlier behaviour: export by the SI Film settings, check and warn only.
function Get-EditorMappingArgument {
    if (!$script:nonCopperEnabled -or !$script:nonCopperPlan -or !@($script:nonCopperPlan.Selected).Count) { return '' }
    if ($script:runRelease -eq '17.2') {
        Note '非銅層：17.2 尚未確認 Mapping 介面，依 SI 原本的 Film 設定匯出，只檢查提醒。'
        return ''
    }
    try {
        Assert-MappingExportHelp $script:job
        $copper = @(ConvertFrom-FilmSnapshot (TextFile 'film_after.tsv'))
        $layerLines = @((TextFile 'layers.tsv') -split '\r?\n' | Where-Object { $_ -cmatch '^LAYER\t' })
        if ($copper.Count -ne $layerLines.Count) { throw '銅層 Film 記錄與 layers.tsv 張數不一致。' }
        foreach ($row in $copper) { if (!$row.Domain -or !$row.Mapping) { throw ('銅層 Film 尚未完成修正：' + $row.Film) } }
        $template = Join-Path $script:batch 'installed_LayerMappingCfg.txt'
        $categories = Get-NonCopperCategories ([IO.File]::ReadAllText($template,[Text.Encoding]::Default))
        $extra = @()
        foreach ($sel in @($script:nonCopperPlan.Selected)) {
            if (!$categories.ContainsKey($sel.Type)) { throw ('安裝範本未確認 ' + $script:nonCopperTypes[$sel.Type].Label + ' 的 Mapping 類別') }
            $extra += [pscustomobject]@{ Layer=$sel.Label; Film=$sel.Film; Category='mapped'; Token=$categories[$sel.Type] }
        }
        [IO.File]::WriteAllLines((JobPath 'layer_mapping.cfg'),[string[]]@(ConvertTo-FilmMapping (@($copper) + @($extra))),[Text.Encoding]::ASCII)
        $script:nonCopperPlan.Mapped = $true
        $script:nonCopperPlan.Source = '原流程 Mapping 檔'
        Note ('原流程改以 Mapping 檔匯出：銅層 {0} 張、非銅層 {1} 張（{2}）。' -f $copper.Count,$extra.Count,(($extra | ForEach-Object { $_.Film }) -join '、'))
        return ' -x layer_mapping.cfg'
    } catch {
        Note ('非銅層：原流程無法使用 Mapping 檔，改依 SI 原本的 Film 設定匯出，只檢查提醒：' + $_.Exception.Message)
        return ''
    }
}
# Main flow, after the copper checks. Never throws.
function Invoke-NonCopperXmlCheck($facts,$features) {
    $script:nonCopperXmlNames = @()
    if (!$script:nonCopperEnabled -or !$script:nonCopperPlan) { return }
    try {
        $plan = $script:nonCopperPlan
        foreach ($text in @($plan.Notes)) { Note ('非銅層提醒：' + $text) }
        if (!@($plan.Selected).Count) { Note '非銅層：SI 未找到可判定的 SolderMask／PasteMask／Silkscreen Film。'; return }
        $rows = @(Test-NonCopperXml $plan.Selected $facts $features)
        $lines = @("# label`tfilm`tstatus`txml_layer`txml_function`tdetail")
        foreach ($r in $rows) { $lines += ($r.Label + "`t" + $r.Film + "`t" + $r.Status + "`t" + $r.XmlLayer + "`t" + $r.XmlFunction + "`t" + $r.Detail) }
        [IO.File]::WriteAllLines((JobPath 'noncopper_check.tsv'),[string[]]$lines,[Text.Encoding]::UTF8)
        $ok = @($rows | Where-Object { $_.Status -eq 'OK' })
        $script:nonCopperXmlNames = @($rows | Where-Object { $_.Status -in @('OK','EMPTY','MISMATCH') } | ForEach-Object { $_.XmlLayer })
        Note ('非銅層核對（{0}）：{1}／{2} 張 Film 通過。' -f $plan.Source,$ok.Count,$rows.Count)
        foreach ($r in @($rows | Where-Object { $_.Status -ne 'OK' })) {
            $hint = ''
            if ($r.Status -eq 'MISMATCH') { $hint = '；請在 SI 的 IPC2581 Layer Mapping 修正此 Film 的勾選欄位' }
            Note ('非銅層警告：' + $r.Label + '（' + $r.Film + '）' + $r.Detail + $hint)
        }
    } catch { Note ('非銅層核對未完成，本張只以銅層結果為準：' + $_.Exception.Message) }
}
function Invoke-NonCopperImportCheck([string]$fileName) {
    if (!$script:nonCopperEnabled -or !@($script:nonCopperXmlNames).Count) { return }
    try {
        $layers = @((TextFile $fileName) -split '\r?\n' | Where-Object { $_ -match '^ipc[_-]' } | ForEach-Object { $_.Substring(4) })
        $missing = @($script:nonCopperXmlNames | Where-Object { $layers -notcontains $_ })
        if ($missing.Count) { Note ('非銅層警告：' + $fileName + ' 未出現 IPC 參考層 ' + ($missing -join '、') + '；請在成品中人工確認。') }
        else { Note ('非銅層：' + @($script:nonCopperXmlNames).Count + ' 層已出現在 IPC 參考層（' + $fileName + '）。') }
    } catch { Note ('非銅層匯入檢查未完成：' + $_.Exception.Message) }
}
function Initialize-NonCopperRules {
    if ($script:nonCopperRulesReady) { return }
    $script:nonCopperRulesReady = $true
    try { Test-NonCopperRules; Note '非銅層（SolderMask／PasteMask／Silkscreen）規則自我檢查通過。' }
    catch { $script:nonCopperEnabled = $false; Note ('非銅層規則自我檢查失敗，本次只核對銅層：' + $_.Exception.Message) }
}
# Runs once on the user's Windows host.
function Test-NonCopperRules {
    $expectedNames = @('SolderMask_TOP','SolderMask_BOT','PasteMask_TOP','PasteMask_BOT','Silkscreen_TOP','Silkscreen_BOT')
    foreach ($fixture in @('films_sample.prm','films_14layer.prm')) {
        $parameters = ConvertFrom-SiParameters (Read-SiParameterXml (Join-Path $base ('test_data\' + $fixture)))
        $plan = Get-NonCopperFilms $parameters.Films
        $names = @($plan.Selected | ForEach-Object { $_.Film })
        if ($names.Count -ne 6 -or @(Compare-Object $expectedNames $names -CaseSensitive -SyncWindow 0).Count) { throw ('非銅層 Film 判定測試失敗：' + $fixture + ' → ' + ($names -join ',')) }
        foreach ($name in $expectedNames) {
            $film = @($parameters.Films | Where-Object { $_.Name -ceq $name })[0]
            if (Get-NonCopperBlockIssue $film) { throw ('非銅層 Film 設定測試失敗：' + $name) }
        }
    }
    $f = { param($n,$m) [pscustomobject]@{ Name=$n; Members=$m } }
    $only = Get-NonCopperFilms @((& $f 'Component_Top' @('PACKAGE GEOMETRY/SILKSCREEN_TOP','REF DES/SILKSCREEN_TOP')))
    if ($only.Selected.Count -ne 0 -or $only.Notes.Count -ne 1) { throw '非銅層測試失敗：Component 不可視為絲印。' }
    $two = Get-NonCopperFilms @((& $f 'PasteMask_TOP' @('PIN/PASTEMASK_TOP')),(& $f 'PM_TOP_2' @('PIN/PASTEMASK_TOP')))
    if ($two.Selected.Count -ne 0 -or $two.Notes.Count -ne 1) { throw '非銅層測試失敗：多張候選未被擋下。' }
    $mixed = Get-NonCopperFilms @((& $f 'MASK_TOP' @('PIN/SOLDERMASK_TOP','PIN/PASTEMASK_TOP')))
    if ($mixed.Selected.Count -ne 0) { throw '非銅層測試失敗：混合 Film 未被擋下。' }
    $copper = Get-NonCopperFilms @((& $f 'TOP' @('ETCH/TOP','PIN/SOLDERMASK_TOP')))
    if ($copper.Selected.Count -ne 0) { throw '非銅層測試失敗：銅層 Film 不可納入。' }
    # Category words as listed by the 17.4 IPC2581_LayerMappingCfg.txt template.
    $template = "#      OUTER_COPPER_LAYERS`n#      INNER_COPPER_LAYERS`n#      DOCUMENTATION_LAYERS`n#      SOLDERMASK_LAYERS`n#      SOLDERPASTE_LAYERS`n#      SILKSCREEN_LEGEND_LAYERS`n#      MISCELLANEOUS_FAB_LAYERS`nSS_TOP,        SILKSCREEN_LEGEND_LAYERS"
    $cat = Get-NonCopperCategories $template
    if ($cat['SOLDERMASK'] -cne 'SOLDERMASK_LAYERS' -or $cat['PASTEMASK'] -cne 'SOLDERPASTE_LAYERS' -or $cat['SILKSCREEN'] -cne 'SILKSCREEN_LEGEND_LAYERS') { throw '非銅層 Mapping 類別讀取測試失敗。' }
    if ((Get-NonCopperCategories 'OUTER_COPPER_LAYERS').Count -ne 0) { throw '非銅層 Mapping 類別不可猜測。' }
    $map = @(ConvertTo-FilmMapping @([pscustomobject]@{Layer='TOP';Film='TOP';Category='outer'},[pscustomobject]@{Layer='PasteMask TOP';Film='PasteMask_TOP';Category='mapped';Token='SOLDERPASTE_LAYERS'}))
    if ($map.Count -ne 3 -or $map[2] -cne 'PasteMask_TOP, SOLDERPASTE_LAYERS') { throw '非銅層 Mapping 寫入測試失敗。' }
    $rejected = $false; try { $null = ConvertTo-FilmMapping @([pscustomobject]@{Layer='x';Film='x';Category='mapped';Token='bad token'}) } catch { $rejected = $true }
    if (!$rejected) { throw '非銅層 Mapping 類別防呆測試失敗。' }
    $dump = "# film`tdomains`tipc2581`tmembers`nPasteMask_TOP`tipc2581`tx`tPIN/PASTEMASK_TOP|VIA CLASS/PASTEMASK_TOP`nTOP`t`t`tETCH/TOP"
    $films = @(ConvertFrom-FilmDump $dump)
    if ($films.Count -ne 2 -or $films[0].Members.Count -ne 2 -or $films[1].Ipc.Count -ne 0) { throw 'Film 清單解析測試失敗。' }
    $facts = [pscustomobject]@{ Layers=@(
        [pscustomobject]@{Name='PasteMask_TOP';Function='SOLDERMASK';Side='TOP'},
        [pscustomobject]@{Name='SOLDERMASK_TOP';Function='SOLDERMASK';Side='TOP'},
        [pscustomobject]@{Name='SST';Function='SILKSCREEN';Side='TOP'}) }
    $features = @{ 'PasteMask_TOP'=$true; 'SOLDERMASK_TOP'=$true }
    $sel = @(
        [pscustomobject]@{Type='PASTEMASK';Side='TOP';Label='PasteMask TOP';Film='PasteMask_TOP'},
        [pscustomobject]@{Type='SOLDERMASK';Side='TOP';Label='SolderMask TOP';Film='SolderMask_TOP'},
        [pscustomobject]@{Type='SILKSCREEN';Side='TOP';Label='Silkscreen TOP';Film='Silkscreen_TOP'},
        [pscustomobject]@{Type='SOLDERMASK';Side='BOTTOM';Label='SolderMask BOTTOM';Film='SolderMask_BOT'})
    $status = @(Test-NonCopperXml $sel $facts $features | ForEach-Object { $_.Status })
    if (($status -join ',') -cne 'MISMATCH,OK,EMPTY,MISSING') { throw ('非銅層 XML 核對測試失敗：' + ($status -join ',')) }
}
