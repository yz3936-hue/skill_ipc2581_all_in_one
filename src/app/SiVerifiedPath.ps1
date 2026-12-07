# V47: current-input eligibility; legacy full-XML records remain diagnostics only.
$script:siExportOptions='-f 1.02 -u INCH -l -R -b -c -p -t -d -n -O -I -D -M -S -e'
function Get-SiPropertyHash {
    if (Test-Path -LiteralPath (JobPath 'props.atr') -PathType Leaf) { return (Get-FileHash -LiteralPath (JobPath 'props.atr') -Algorithm SHA256).Hash }
    return 'NONE'
}
function Get-SiProof([string]$path) {
    $originalHash=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    if (!$script:siProofReady) {
        if (-not ('SiXmlProof' -as [type])) { Add-Type -Path (Join-Path $base 'SiXmlProof.cs') -ReferencedAssemblies @('System.dll','System.Core.dll','System.Xml.dll') }
        [SiXmlProof]::SelfTest(); $script:siProofReady=$true
        Note 'SI XML 全文驗證器自我檢查通過。'
    }
    $scan=New-Object SiXmlProof($path); $clock=[Diagnostics.Stopwatch]::StartNew(); $next=15
    try {
        while (!$scan.IsCompleted) {
            [Windows.Forms.Application]::DoEvents()
            if ($script:cancelled) { $scan.Cancel(); throw '已取消 SI XML 全文驗證。' }
            if ($script:session -and $script:session.HasExited) { $scan.Cancel(); throw 'SI XML 驗證期間 Editor 已結束。' }
            if ($clock.Elapsed.TotalSeconds -ge 180) { $scan.Cancel(); throw 'SI XML 全文驗證超過 180 秒。' }
            if ($clock.Elapsed.TotalSeconds -ge $next) { Note "SI XML 全文驗證已等候 $next 秒。"; $next+=15 }
            Start-Sleep -Milliseconds 100
        }
        if ($script:cancelled) { throw '已取消 SI XML 全文驗證。' }
        $result=$scan.GetResult()
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -cne $originalHash) { throw 'XML 在全文驗證期間發生變動。' }
        return $result
    } finally { $scan.Dispose() }
}
function Get-SiExportBuild([string]$log) {
    $m=[regex]::Matches($log,'(?im)^\s*\(\s*Software Version\s*:\s*([0-9]+\.[0-9]+[^\s)]*)\s*\)')
    if ($m.Count -ne 1) { throw '無法確認本次匯出器完整版本。' }
    return $m[0].Groups[1].Value
}
function Assert-SiUnchanged([string]$sourceHash) {
    if ($script:cancelled) { throw '已取消，不啟動後續 SI／匯入流程。' }
    if ($script:directProcessUnclosed) { throw '未確認 SI 子程序已結束，停止。' }
    if ($script:session -and $script:session.HasExited) { throw '專用 Editor 已結束，停止。' }
    if ((Get-FileHash -LiteralPath (JobPath 'source.brd') -Algorithm SHA256).Hash -ne $sourceHash) { throw 'SI 工作副本內容變動，停止。' }
}
function Assert-SiCertificate($cert,[string]$sourceHash,[string]$propertyHash,$layers) {
    if (!$cert -or $cert.Schema -ne 1 -or $cert.Algorithm -cne 'IPC2581-VerifiedXml-v1' -or
        $cert.SourceHash -cne $sourceHash -or $cert.PropertyHash -cne $propertyHash -or
        $cert.Release -cne $script:runRelease -or $cert.Options -cne $script:siExportOptions -or
        $cert.ProofDigest -cnotmatch '^[0-9A-F]{64}$' -or
        $cert.ExportBuild -notmatch ('^' + [regex]::Escape($script:runRelease) + '(?![0-9])[^\s]*$')) { throw '已驗證 SI 設定的版本、內容或參數不符。' }
    if (@($cert.Layers).Count -ne $layers.Count -or @($cert.Films).Count -ne $layers.Count -or $layers.Count -lt 2) { throw '已驗證 SI 的銅層數不符。' }
    $seen=@{}
    for ($i=0;$i -lt $layers.Count;$i++) {
        $a=$cert.Layers[$i];$b=$layers[$i];$film=$cert.Films[$i]
        $category='inner';if ($b.Name -in @('TOP','BOTTOM')) { $category='outer' }
        if ($a.Name -cne $b.Name -or $a.Sort -ne $b.Sort -or $a.Polarity -cne $b.Polarity -or
            $film.Layer -cne $b.Name -or $film.Category -cne $category -or
            [string]::IsNullOrWhiteSpace($film.Film) -or $seen.ContainsKey($film.Film)) { throw '已驗證 SI 的層名／順序／正負片／Film 對應不符。' }
        $seen[$film.Film]=$true
    }
    $null=@(ConvertTo-FilmMapping $cert.Films)
}
function Get-SiCertificateName([string]$sourceHash,[string]$propertyHash) {
    if ($sourceHash -cnotmatch '^[0-9A-F]{64}$' -or $propertyHash -cnotmatch '^(NONE|[0-9A-F]{64})$' -or $script:runRelease -notin @('17.2','17.4','24.1','25.1')) { throw 'SI 驗證索引格式不符。' }
    return ($sourceHash + '_' + $script:runRelease + '_' + $propertyHash + '.json')
}
function Test-SiCertificateRules {
    $sourceHash='A' * 64
    $layers=@([pscustomobject]@{Name='TOP';Sort=1;Polarity='POSITIVE'},[pscustomobject]@{Name='L2_GND';Sort=3;Polarity='NEGATIVE'},[pscustomobject]@{Name='BOTTOM';Sort=5;Polarity='POSITIVE'})
    $cert=[pscustomobject]@{Schema=1;Algorithm='IPC2581-VerifiedXml-v1';SourceHash=$sourceHash;PropertyHash='NONE';Release=$script:runRelease;Options=$script:siExportOptions;ExportBuild=($script:runRelease+'S001');ProofDigest=('B'*64);Layers=$layers;Films=@(
        [pscustomobject]@{Layer='TOP';Film='TOP';Category='outer'},[pscustomobject]@{Layer='L2_GND';Film='L2';Category='inner'},[pscustomobject]@{Layer='BOTTOM';Film='BOTTOM';Category='outer'})}
    Assert-SiCertificate $cert $sourceHash 'NONE' $layers
    $mutations=@(
        {param($c) $c.SourceHash='C'*64}, {param($c) $c.PropertyHash='C'*64}, {param($c) $c.Release='99.1'},
        {param($c) $c.Options+=' -y'}, {param($c) $c.ProofDigest='INVALID'}, {param($c) $c.Algorithm='OTHER'},
        {param($c) $c.ExportBuild='99.1S001'}, {param($c) $c.Schema=2},
        {param($c) $c.Layers[1].Name='L2'}, {param($c) $c.Layers[1].Sort=4}, {param($c) $c.Layers[1].Polarity='POSITIVE'},
        {param($c) $c.Films[1].Film='TOP'}, {param($c) $c.Films[1].Category='outer'}, {param($c) $c.Films[1].Film="L2`nBAD"},
        {param($c) $c.Films=@($c.Films[0],$c.Films[2])})
    foreach ($mutation in $mutations) {
        $copy=$cert | ConvertTo-Json -Depth 7 | ConvertFrom-Json; & $mutation $copy
        $rejected=$false;try { Assert-SiCertificate $copy $sourceHash 'NONE' $layers } catch { $rejected=$true }
        if (!$rejected) { throw 'SI 驗證紀錄防呆測試失敗。' }
    }
    foreach ($bad in @('..\board','ABC',('G'*64))) {
        $rejected=$false;try { $null=Get-SiCertificateName $bad 'NONE' } catch { $rejected=$true }
        if (!$rejected) { throw 'SI 驗證索引測試失敗。' }
    }
}
function Get-SiCertificate([string]$sourceHash,[string]$propertyHash,$layers) {
    $name=Get-SiCertificateName $sourceHash $propertyHash
    $local=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'IPC2581_Overlay\verified_si_v40'
    foreach ($directory in @($local,(Join-Path $base 'verified_si'))) {
        $path=Join-Path $directory $name
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        try {
            if ((Get-Item -LiteralPath $path).Length -gt 1MB) { throw 'SI 設定大小異常。' }
            $cert=[IO.File]::ReadAllText($path,[Text.Encoding]::UTF8) | ConvertFrom-Json
            Assert-SiCertificate $cert $sourceHash $propertyHash $layers
            $script:siCertificatePath=$path
            return $cert
        } catch { Note ('略過不符的 SI 驗證紀錄：' + $_.Exception.Message) }
    }
    return $null
}
function Invoke-SiMappedExport([string]$directory,$films,$extraRows=@()) {
    Assert-MappingExportHelp $directory
    # v49: optional SolderMask/PasteMask/Silkscreen rows follow the copper rows.
    [IO.File]::WriteAllLines((Join-Path $directory 'layer_mapping.cfg'),[string[]]@(ConvertTo-FilmMapping (@($films) + @($extraRows))),[Text.Encoding]::ASCII)
    $arguments='..\source.brd -o source ' + $script:siExportOptions + ' -x layer_mapping.cfg'
    if (Test-Path -LiteralPath (JobPath 'props.atr') -PathType Leaf) { $arguments+=' -g ..\props.atr' }
    $r=Invoke-SiDirectProcess $script:exporter $arguments $directory 'mapping_export' 180
    if ($r.ExitCode -ne 0) { throw ('Mapping 匯出結束碼：' + $r.ExitCode) }
    $log=[IO.File]::ReadAllText((Join-Path $directory 'ipc2581_out.log'),[Text.Encoding]::Default)
    Assert-SiExportLog $log
    $m=[regex]::Matches($log,'(?im)^BRD file:[ \t]*(.+?)[ \t]*\r?$')
    if ($m.Count -ne 1) { throw 'Mapping 匯出來源不唯一。' }
    $path=$m[0].Groups[1].Value.Trim().Trim('"').Replace('/','\')
    if (![IO.Path]::IsPathRooted($path)) { $path=Join-Path $directory $path }
    if (![string]::Equals([IO.Path]::GetFullPath($path),[IO.Path]::GetFullPath((JobPath 'source.brd')),[StringComparison]::OrdinalIgnoreCase)) { throw 'Mapping 匯出不是本張原 SI 副本。' }
    if ($log -notmatch '(?im)^IPC2581 layer mapping configuration file:\s*layer_mapping\.cfg\s*$') { throw '匯出紀錄未確認使用本次 Mapping。' }
    return $log
}
function Try-DirectSiExport([string]$sourceHash) {
    $script:directExpectedLayers=$null; $script:directXmlHash=$null; $script:directXmlFeatures=$null; $script:directXmlFacts=$null; $script:nonCopperPlan=$null
    $script:directProcessUnclosed=$false; $script:pendingSiCertificate=$null; $script:siCertificatePath=$null
    $script:siParameterCandidate=$null
    $directory=JobPath 'fast_si'; [void][IO.Directory]::CreateDirectory($directory)
    $decision=[ordered]@{Mode='pending';Reason='';SourceHash=$sourceHash;SelectedRelease=$script:runRelease;CompareWithBaseline=[bool]$script:siCompareEnabled;Certificate=$null;EligibilityPolicy='current_input_v47';ExpectedLayers=@();FilmBuild=$null;FilmOptionPolicy='record_only:full_contact,fill_out_shapes,flash_unconnect_pads';RecordedFilmOptions=@();Proof=$null}
    try {
        if (!$script:siDirectEnabled) { $decision.Mode='disabled';$decision.Reason='未勾選免開 SI，使用原流程。';Note $decision.Reason;return $false }
        $failure=$null; $propertyHash=Get-SiPropertyHash
        try {
            Assert-SiDirectRelease $script:runRelease
            Assert-SiExtractTool $directory
            Copy-Item -LiteralPath (Join-Path $base 'si_layers_view.txt') -Destination (Join-Path $directory 'layers_view.txt')
            $r=Measure-Step 'SI 獨立銅層查詢' { Invoke-SiDirectProcess $script:extractor '..\source.brd layers_view.txt layers_extract.txt' $directory 'extracta_layers' 120 }
            if ($r.ExitCode -ne 0) { throw 'extracta 未完成獨立銅層查詢。' }
            $text=[IO.File]::ReadAllText((Join-Path $directory 'layers_extract.txt'),[Text.Encoding]::Default)
            $layers=@(ConvertFrom-SiLayerExtract $text (JobPath 'source.brd') $directory)
            $script:directExpectedLayers=$layers; $decision.ExpectedLayers=@($layers | Select-Object Name,Sort,Polarity)
            $layers | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $directory 'expected_copper.json') -Encoding UTF8
            $native=Measure-Step 'SI 原生 Film 參數查詢' { Read-SiNativeFilms $directory $layers }
            $films=@($native.CopperFilms);$decision.FilmBuild=$native.Build
            $decision.RecordedFilmOptions=@($films | Select-Object Layer,Film,RecordedPlotOptions)
            Assert-PrmFirstDirectProfile $native.Parameters $films $native.Build
            $extraRows=@(Get-DirectNonCopperRows $native.Parameters)
            if ($extraRows.Count) { Note ('免開 SI 一併匯出非銅層：' + (($extraRows | ForEach-Object { $_.Film }) -join '、')) }
            $log=Measure-Step 'SI 免開檔 Mapping 匯出' { Invoke-SiMappedExport $directory $films $extraRows }
            $build=Get-SiExportBuild $log
            if ($build -cne $native.Build) { throw '匯出器與 Film 查詢工具修訂版本不同。' }
            $xml=Join-Path $directory 'source.xml'
            $features=Feature-Names $xml
            Assert-SiDirectCoverage $layers $features $script:lastXmlFacts
            $facts=$script:lastXmlFacts
            Assert-DirectNonCopperXml $facts $features
            $facts | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $directory 'xml_layer_facts.json') -Encoding UTF8
            $proof=Measure-Step 'SI 免開檔 XML 全文驗證' { Get-SiProof $xml }
            $decision.Proof=$proof
            $candidateHash=(Get-FileHash -LiteralPath $xml -Algorithm SHA256).Hash
            $script:siParameterCandidate=[pscustomobject]@{Path=$xml;Hash=$candidateHash;Films=$films;Build=$build;Facts=$facts;Proof=$proof;PropertyHash=$propertyHash}
        } catch { $failure=$_.Exception.Message; $script:siParameterCandidate=$null }
        Assert-SiUnchanged $sourceHash
        if ((Get-SiPropertyHash) -cne $propertyHash) { throw '屬性設定在 SI 預檢期間改變，停止。' }
        if ($failure) {
            $script:nonCopperPlan=$null
            $decision.Mode='fallback';$decision.Reason=$failure
            if (Test-Path -LiteralPath (Join-Path $directory 'source.xml')) { [IO.File]::WriteAllText((Join-Path $directory 'keep_xml'),$failure,[Text.Encoding]::UTF8) }
            Note ('本張使用原 SI 準備流程：' + $failure);return $false
        }
        if ($script:siCompareEnabled) {
            $decision.Mode='comparison';$decision.Reason='免開檔候選完成；接著執行原流程做銅層／鑽孔對照，成品使用原流程 XML。'
            Note $decision.Reason;return $false
        }
        # Promotion is outside the fallback catch; a partial handoff must stop.
        foreach ($name in @('source.xml','ipc2581_out.log','layers.tsv','source_direct.ready')) {
            if (Test-Path -LiteralPath (JobPath $name)) { throw ('SI 交接檔已存在：' + $name) }
        }
        $script:directXmlHash=$candidateHash
        $script:directXmlFacts=$facts
        [IO.File]::Move($xml,(JobPath 'source.xml'))
        [IO.File]::Copy((Join-Path $directory 'ipc2581_out.log'),(JobPath 'ipc2581_out.log'))
        $report=@($films | ForEach-Object { 'LAYER' + "`t" + $_.Layer + "`t" + $_.Film }) + @('READY')
        [IO.File]::WriteAllLines((JobPath 'layers.tsv'),[string[]]$report,[Text.Encoding]::Default)
        $script:directXmlFeatures=$features
        Signal 'source_direct.ready'
        $decision.Mode='direct'
        $decision.Reason='本次原生 Film、獨立銅層、工具版本與 XML 檢查通過；不要求曾跑過相同 SI。額外非銅層保留。'
        Note '免開 SI 已通過：本張略過 SI Editor 開檔與 Film 另存；繼續 Final 匯入。'
        Note '本次依當前檢查放行，未執行原流程對照；額外非銅層不影響放行。'
        return $true
    } catch { $decision.Mode='stopped';$decision.Reason=$_.Exception.Message;throw }
    finally { [pscustomobject]$decision | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $directory 'decision.json') -Encoding UTF8 }
}
function Invoke-SiOptionalComparison([bool]$direct,[string]$sourceHash,$maps,$features) {
    if ($direct -or !$script:siDirectEnabled) { return }
    if (!$script:siCompareEnabled) {
        Note '未勾選與原流程對照：略過額外全文對照與存證；銅層／匯入結果檢查仍照常執行。'
        return
    }
    Measure-Step 'SI 免開檔與原流程銅層／鑽孔對照' { Learn-SiCertificate $sourceHash $maps $features }
}
function Learn-SiCertificate([string]$sourceHash,$maps,$referenceFeatures) {
    if (!$script:siDirectEnabled -or !$script:siCompareEnabled -or !$script:directExpectedLayers -or $script:runRelease -eq '17.2') { return }
    $directory=JobPath 'mapping_probe';[void][IO.Directory]::CreateDirectory($directory)
    $referencePath=JobPath 'source.xml'; $referenceHash=(Get-FileHash -LiteralPath $referencePath -Algorithm SHA256).Hash
    $referenceFacts=$script:lastXmlFacts; $propertyHash=Get-SiPropertyHash
    $result=[ordered]@{Status='pending';Reason='';SourceHash=$sourceHash;ReferenceHash=$referenceHash;ReferenceProof=$null;ProbeProof=$null;ScopeComparison=$null}
    try {
        try {
            Assert-SiUnchanged $sourceHash
            $pairs=@($maps | ForEach-Object { [pscustomobject]@{Layer=$_.Groups[1].Value;Film=$_.Groups[2].Value} })
            $before=@(ConvertFrom-FilmSnapshot (TextFile 'film_before.tsv'));$after=@(ConvertFrom-FilmSnapshot (TextFile 'film_after.tsv'))
            Assert-FilmSnapshots $before $after $pairs
            Assert-SiDirectCoverage $script:directExpectedLayers $referenceFeatures $referenceFacts
            $candidate=$script:siParameterCandidate
            if ($candidate) {
                if ((Get-FileHash -LiteralPath $candidate.Path -Algorithm SHA256).Hash -cne $candidate.Hash -or $candidate.PropertyHash -cne $propertyHash) { throw '免開檔候選 XML／屬性已改變。' }
                Assert-FilmSnapshots $before $after $candidate.Films
                $probePath=$candidate.Path
                $probeBuild=$candidate.Build
                $result.ProbeProof=$candidate.Proof
                $result['CandidateOrigin']='techfile before Editor SI open'
            } else {
                $log=Invoke-SiMappedExport $directory $before
                $probePath=Join-Path $directory 'source.xml';$features=Feature-Names $probePath
                Assert-SiDirectCoverage $script:directExpectedLayers $features $script:lastXmlFacts
                $probeBuild=Get-SiExportBuild $log
                $result.ProbeProof=Get-SiProof $probePath
            }
            $referenceBuild=Get-SiExportBuild (TextFile 'ipc2581_out.log')
            if ($probeBuild -cne $referenceBuild) { throw '對照匯出器版本不同。' }
            $result.ReferenceProof=Get-SiProof $referencePath
            if ($result.ReferenceProof.Digest -cne $result.ProbeProof.Digest) {
                $result.ScopeComparison=Compare-SiLayerProof $referencePath $probePath
                if (!$result.ScopeComparison.Equal) { throw ('銅層／鑽孔對照不同：'+($result.ScopeComparison.ChangedSections -join ', ')) }
                $result.Status='scope_verified';$result.Reason='銅層／鑽孔及其引用定義、網路資料對照通過；非銅圖層不列入一致性判斷。此為範圍對照，不寫入全文相等存證。'
            } else {
            $script:pendingSiCertificate=[pscustomobject]@{
                Schema=1;Algorithm='IPC2581-VerifiedXml-v1';SourceHash=$sourceHash;PropertyHash=$propertyHash
                Release=$script:runRelease;ExportBuild=$referenceBuild;Options=$script:siExportOptions
                ProofDigest=$result.ReferenceProof.Digest;Layers=@($script:directExpectedLayers | Select-Object Name,Sort,Polarity)
                Films=@($before | Select-Object Layer,Film,Category);Evidence='v47 optional full XML reference comparison'
                CreatedUtc=[DateTime]::UtcNow.ToString('o')
            }
            Assert-SiCertificate $script:pendingSiCertificate $sourceHash $propertyHash $script:directExpectedLayers
            $result.Status='verified_pending_delivery';$result.Reason='全文對照通過；交付後保存診斷紀錄，免開 SI 不以此紀錄作為門檻。'
            }
        } catch { $result.Status='not_learned';$result.Reason=$_.Exception.Message;$script:pendingSiCertificate=$null }
        Assert-SiUnchanged $sourceHash
        if ((Get-FileHash -LiteralPath $referencePath -Algorithm SHA256).Hash -cne $referenceHash -or (Get-SiPropertyHash) -cne $propertyHash) { throw '正式 XML 或屬性設定在對照期間改變，停止。' }
        if ($script:siParameterCandidate -and (Get-FileHash -LiteralPath $script:siParameterCandidate.Path -Algorithm SHA256).Hash -cne $script:siParameterCandidate.Hash) { throw '免開檔候選 XML 在對照期間變動，停止。' }
        Note ('SI 免開檔對照：' + $result.Reason)
    } catch { $result.Status='stopped';$result.Reason=$_.Exception.Message;$script:pendingSiCertificate=$null;throw }
    finally {
        $script:lastXmlFacts=$referenceFacts
        if ($result.Status -notin @('verified_pending_delivery','scope_verified') -and ((Test-Path -LiteralPath (Join-Path $directory 'source.xml')) -or $script:siParameterCandidate)) {
            [IO.File]::WriteAllText((Join-Path $directory 'keep_xml'),$result.Reason,[Text.Encoding]::UTF8)
        }
        [pscustomobject]$result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $directory 'comparison.json') -Encoding UTF8
    }
}
# Isolated writer is also exercised by Test_V46.ps1 using temporary directories.
function Write-SiCertificateRecord($cert,[string]$directory,[string]$jobDirectory) {
    $state=[ordered]@{Status='pending';Operation='';Stage='prepare';Path=$null;TempPath=$null;BackupPath=$null;Committed=$false;Verified=$false;TimeUtc=[DateTime]::UtcNow.ToString('o');Error=$null;CleanupWarnings=@()}
    $temp=$null;$backup=$null
    try {
        $marker=Join-Path $jobDirectory 'si_certificate_saved.txt'
        if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker -ErrorAction Stop }
        $name=Get-SiCertificateName $cert.SourceHash $cert.PropertyHash
        Assert-SiCertificate $cert $cert.SourceHash $cert.PropertyHash $cert.Layers
        [void][IO.Directory]::CreateDirectory($directory)
        $path=Join-Path $directory $name
        $token=[Guid]::NewGuid().ToString('N')
        $temp=Join-Path $directory ($token+'.tmp')
        $backup=Join-Path $directory ($token+'.bak')
        $state.Path=$path;$state.TempPath=$temp;$state.BackupPath=$backup
        $state.Stage='write_temp'
        $cert | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath $temp -Encoding UTF8 -ErrorAction Stop
        $roundtrip=[IO.File]::ReadAllText($temp,[Text.Encoding]::UTF8) | ConvertFrom-Json
        Assert-SiCertificate $roundtrip $cert.SourceHash $cert.PropertyHash $cert.Layers
        $hash=(Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash
        $state.Stage='commit'
        if ([IO.File]::Exists($path)) {
            if ((Get-Item -LiteralPath $path -ErrorAction Stop).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '驗證紀錄為連結檔，略過寫入。' }
            $state.Operation='updated'
            # Explicit same-directory backup avoids PowerShell's null-string binding.
            # No delete/copy fallback: failed replacement must preserve the old record.
            [IO.File]::Replace($temp,$path,$backup)
        } else {
            $state.Operation='created'
            [IO.File]::Move($temp,$path)
        }
        $state.Committed=$true;$state.Stage='readback'
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -cne $hash) { throw 'SI 驗證紀錄寫入後雜湊不符。' }
        $stored=[IO.File]::ReadAllText($path,[Text.Encoding]::UTF8) | ConvertFrom-Json
        Assert-SiCertificate $stored $cert.SourceHash $cert.PropertyHash $cert.Layers
        $state.Verified=$true;$state.Stage='success_marker'
        [IO.File]::WriteAllText($marker,$path,[Text.Encoding]::UTF8)
        $state.Status='saved';$state.Stage='complete'
    } catch {
        $state.Status='failed'
        $state.Error=[ordered]@{Type=$_.Exception.GetType().FullName;Message=$_.Exception.Message;Detail=$_.Exception.ToString();HResult=$_.Exception.HResult;ScriptStackTrace=$_.ScriptStackTrace}
    } finally {
        # Retain the backup if commit/readback/marker did not complete successfully.
        $cleanup=@($temp)
        if ($state.Status -eq 'saved') { $cleanup+=@($backup) }
        foreach ($item in $cleanup) {
            if (!$item) { continue }
            try { if ([IO.File]::Exists($item)) { [IO.File]::Delete($item) } }
            catch { $state.CleanupWarnings+=($_.Exception.Message) }
        }
        try {
            [pscustomobject]$state | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $jobDirectory 'si_certificate_save.json') -Encoding UTF8 -ErrorAction Stop
        } catch { Note ('SI 存證診斷紀錄寫入失敗：' + $_.Exception.Message) }
    }
    return [pscustomobject]$state
}
function Save-SiCertificate {
    if (!$script:pendingSiCertificate) { return }
    try {
        $directory=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'IPC2581_Overlay\verified_si_v40'
        $state=Write-SiCertificateRecord $script:pendingSiCertificate $directory $script:job
        if ($state.Status -ne 'saved') {
            Note ('成品已完成，但未能儲存免開 SI 紀錄：' + $state.Error.Message + '；詳見 si_certificate_save.json（階段：' + $state.Stage + '）。')
        } else {
            $action='新增';if ($state.Operation -eq 'updated') { $action='更新' }
            Note ('已' + $action + '本份 SI 的 XML 全文對照紀錄並讀回驗證成功；下次仍核對內容、原生 Film、執行版本與匯出結果。')
        }
    } catch { Note ('成品已完成，但未能儲存免開 SI 紀錄：' + $_.Exception.ToString()) }
    finally { $script:pendingSiCertificate=$null }
}
