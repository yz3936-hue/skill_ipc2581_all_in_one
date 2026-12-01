function Get-SiLayerProof([string]$path) {
    if (-not ('SiLayerProof' -as [type])) { Add-Type -Path (Join-Path $base 'SiLayerProof.cs') -ReferencedAssemblies @('System.dll','System.Core.dll','System.Xml.dll') }
    $hash=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    $scan=New-Object SiLayerProof($path);$clock=[Diagnostics.Stopwatch]::StartNew();$next=15
    try {
        while (!$scan.IsCompleted) {
            [Windows.Forms.Application]::DoEvents()
            if ($script:cancelled) { $scan.Cancel();throw '已取消銅層／鑽孔對照。' }
            if ($script:session -and $script:session.HasExited) { $scan.Cancel();throw '銅層／鑽孔對照期間 Editor 已結束。' }
            if ($clock.Elapsed.TotalSeconds -ge 180) { $scan.Cancel();throw '銅層／鑽孔對照超過 180 秒。' }
            if ($clock.Elapsed.TotalSeconds -ge $next) { Note "銅層／鑽孔對照已等候 $next 秒。";$next+=15 }
            Start-Sleep -Milliseconds 100
        }
        if ($script:cancelled) { throw '已取消銅層／鑽孔對照。' }
        $result=$scan.GetResult()
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -cne $hash) { throw 'XML 在銅層／鑽孔對照期間變動。' }
        return $result
    } finally { $scan.Dispose() }
}
function Compare-SiLayerResults($reference,$candidate) {
    if ($reference.Algorithm -cne 'IPC2581-CopperDrill-v1' -or $candidate.Algorithm -cne $reference.Algorithm) { throw '銅層／鑽孔對照演算法不一致。' }
    $changed=New-Object 'Collections.Generic.List[string]'
    foreach ($key in $reference.Sections.Keys) {
        if (!$candidate.Sections.ContainsKey($key) -or $reference.Sections[$key] -cne $candidate.Sections[$key]) { $changed.Add([string]$key) }
    }
    foreach ($key in $candidate.Sections.Keys) {
        if (!$reference.Sections.ContainsKey($key)) { $changed.Add([string]$key) }
    }
    return [pscustomobject]@{Algorithm=$reference.Algorithm;Equal=($changed.Count -eq 0);ChangedSections=@($changed.ToArray());
        ReferenceIgnoredArtwork=@($reference.IgnoredArtworkLayers);CandidateIgnoredArtwork=@($candidate.IgnoredArtworkLayers);
        ReferenceSections=$reference.Sections;CandidateSections=$candidate.Sections}
}
function Compare-SiLayerProof([string]$referencePath,[string]$candidatePath) {
    $reference=Get-SiLayerProof $referencePath
    $candidate=Get-SiLayerProof $candidatePath
    return Compare-SiLayerResults $reference $candidate
}
