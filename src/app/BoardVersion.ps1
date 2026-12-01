$script:boardChecks = @{}
$script:versionChecksReady = $true
function Board-Stamp($path) {
    try {
        $file = Get-Item -LiteralPath $path -ErrorAction Stop
        return "$($file.Length)/$($file.LastWriteTimeUtc.Ticks)"
    } catch { return '' }
}
function Board-VersionReason($path) {
    $capacity = @{ '17.2'=0; '17.4'=1; '24.1'=2; '25.1'=3 }
    $rank = @{ '17.2'=0; '17.4'=1; '18.1'=2; '23.1'=2; '24.1'=2; '19.1'=3; '25.1'=3 }
    $selected = [string]$release.SelectedItem
    $check = $script:boardChecks[$path]
    if (!$check -or !$check.Revision -or $check.Stamp -ne (Board-Stamp $path)) {
        return '版本尚未確認，請重查版本'
    }
    if (!$rank.ContainsKey($check.Revision) -or !$capacity.ContainsKey($selected)) {
        return "未知資料庫版本 $($check.Revision)，無法確認相容性"
    }
    if ($rank[$check.Revision] -gt $capacity[$selected]) {
        return '版本過高，無法執行'
    }
    return ''
}
function Version-Blockers {
    $items = @($grid.Rows | ForEach-Object { @{Path=[string]$_.Cells[0].Value; Role='SI'} })
    if ($final.Text) { $items += @{Path=$final.Text; Role='Final'} }
    foreach ($item in $items) {
        $reason = Board-VersionReason $item.Path
        if ($reason) { "$($item.Role)：$($item.Path) — $reason" }
    }
}
function Remove-BoardVersionRequest([string]$path) {
    if (!$path) { return }
    $remaining=@($script:versionQueue.ToArray() | Where-Object { $_ -ine $path })
    $script:versionQueue.Clear()
    foreach ($item in $remaining) { $script:versionQueue.Enqueue($item) }
    $script:boardChecks.Remove($path)
    if ($script:versionProbe -and $script:versionProbe.Path -ieq $path) {
        $probe=$script:versionProbe
        $script:versionProbe=$null
        try { if (!$probe.Process.HasExited) { $probe.Process.Kill() } }
        catch { Note ('Final 已移除；版本查詢程序未能立即停止：' + $_.Exception.Message) }
        finally { $probe.Process.Dispose() }
    }
    if (!$script:versionProbe -and !$script:versionQueue.Count) { $versionTimer.Stop() }
}
function Restart-VersionChecks {
    if ($script:busy) { return }
    $versionTimer.Stop()
    if ($script:versionProbe) {
        try { if (!$script:versionProbe.Process.HasExited) { $script:versionProbe.Process.Kill() } }
        finally { $script:versionProbe.Process.Dispose(); $script:versionProbe = $null }
    }
    $script:versionQueue.Clear()
    $script:boardChecks.Clear()
    foreach ($row in $grid.Rows) { Queue-BoardVersion ([string]$row.Cells[0].Value) }
    Queue-BoardVersion $final.Text
    Refresh-State
}
# Read-only, asynchronous dbstat queries. Keep the original output for diagnosis.
$script:versionQueue = New-Object 'Collections.Generic.Queue[string]'
$script:versionProbe = $null
$versionTimer = New-Object Windows.Forms.Timer
$versionTimer.Interval = 200
function Show-BoardVersion($path,$status,$detail) {
    foreach ($row in $grid.Rows) {
        if ([string]$row.Cells[0].Value -eq $path) {
            $row.Cells[2].Value = $status
            $row.Cells[2].ToolTipText = $detail
        }
    }
    if ($final.Text -eq $path) {
        $finalVersion.Text = "Final BRD 版本：$status"
        $versionTip.SetToolTip($finalVersion,$detail)
    }
}
function Queue-BoardVersion($path) {
    if (!$path) { return }
    $script:boardChecks[$path] = @{ Revision=$null; Stamp=(Board-Stamp $path) }
    Show-BoardVersion $path '等待查詢' ''
    $script:versionQueue.Enqueue($path)
    $versionTimer.Start()
    Refresh-State
}
$versionTimer.Add_Tick({
    if ($script:busy) { return }
    if ($script:versionProbe) {
        $probe = $script:versionProbe
        if (!$probe.Process.HasExited -and $probe.Clock.Elapsed.TotalSeconds -lt 20) { return }
        try {
            if (!$probe.Process.HasExited) {
                $probe.Process.Kill()
                Show-BoardVersion $probe.Path '查詢逾時' 'dbstat 超過 20 秒未完成，請查看 Cadence 安裝與授權。'
            } else {
                $stdout = $probe.Output.Result
                $stderr = $probe.Error.Result
                $detail = ($stdout + [Environment]::NewLine + $stderr).Trim()
                $status = '無法辨識，請看紀錄'
                if ($probe.Process.ExitCode -eq 0) {
                    # Preserve database information exactly. Do not infer product release from revision codes.
                    $lines = @($stdout -split '\r?\n' | Where-Object {
                        $_ -match '(?i)(design|database|drawing).*(revision|version|release)' -and
                        $_ -notmatch '(?i)(reports|usage|copyright)'
                    })
                    if ($lines.Count) { $status = ($lines -join ' / ').Trim() }
                    # dbstat 17.4 returns <full board path>: 17.2.
                    # Match this requested file, not a utility version banner.
                    $normalizedPath = $probe.Path.Replace('\','/')
                    $pattern = '(?im)^\s*"?' + [regex]::Escape($normalizedPath) + '"?\s*:\s*(?<release>[0-9]+\.[0-9]+)\s*$'
                    $match = [regex]::Match($stdout.Replace('\','/'),$pattern)
                    if ($match.Success) {
                        $revision = $match.Groups['release'].Value
                        if ($probe.Stamp -eq (Board-Stamp $probe.Path)) {
                            $script:boardChecks[$probe.Path] = @{ Revision=$revision; Stamp=$probe.Stamp }
                        }
                        # Display aliases only; keep the raw revision for gating and logs.
                        switch ($revision) {
                            '18.1' { $displayVersion = '24.1' }
                            '19.1' { $displayVersion = '25.1' }
                            default { $displayVersion = $revision }
                        }
                        $reason = Board-VersionReason $probe.Path
                        if ($reason) {
                            $status = "DB $displayVersion｜$reason"
                        } else {
                            $status = "DB $displayVersion｜版本預檢通過"
                        }
                        $detail += [Environment]::NewLine + "畫面狀態：$status"
                        $detail += [Environment]::NewLine + 'DB 24.1 為原始 18.1 的統一顯示名稱，包含本次實測的 23.1／24.1；DB 25.1 對應原始 19.1。名稱對照不代表精確存檔版本。預檢通過不保證完整開檔相容性。'
                    }
                }
                Show-BoardVersion $probe.Path $status $detail
                $info.AppendText(("BRD 版本查詢：{0}{1}工具：{2}{1}{3}{1}" -f $probe.Path,[Environment]::NewLine,$probe.Tool,$detail))
            }
        } catch {
            Show-BoardVersion $probe.Path '查詢失敗' $_.Exception.Message
            $info.AppendText("版本查詢失敗：" + $_.Exception.Message + [Environment]::NewLine)
        } finally {
            $probe.Process.Dispose()
            $script:versionProbe = $null
        }
        return
    }
    if (!$script:versionQueue.Count) {
        $versionTimer.Stop()
        Refresh-State
        $blocked = @(Version-Blockers)
        if ($blocked.Count) {
            [void][Windows.Forms.MessageBox]::Show(
                ("目前無法開始疊圖。" + [Environment]::NewLine + ($blocked -join [Environment]::NewLine) +
                [Environment]::NewLine + '版本過高時，請提供較低版本 BRD，或提高執行版本並指定對應程式。查詢未完成或失敗時，請重查版本。'),
                'BRD 版本檢查','OK','Warning')
        }
        return
    }
    $path = $script:versionQueue.Dequeue()
    $process = $null
    try {
        $editor = $script:installations[[string]$release.SelectedItem]
        if (!$editor) { throw '請先指定 Allegro 程式，再按「重查版本」。' }
        $bin = [IO.Path]::GetDirectoryName($editor)
        $candidates = @((Join-Path $bin 'dbstat.exe'),(Join-Path $bin '..\pcb\bin\dbstat.exe'),(Join-Path $bin '..\..\bin\dbstat.exe'))
        $tool = $candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        if (!$tool) { throw '找不到此安裝目錄的 dbstat.exe。請指定其他已安裝版本後重查。' }
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $tool
        $psi.Arguments = '-v "' + $path + '"'
        $psi.WorkingDirectory = [IO.Path]::GetTempPath()
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        Set-CadenceEnvironment $psi $editor
        $process = [Diagnostics.Process]::Start($psi)
        $script:versionProbe = @{
            Path=$path; Tool=$tool; Process=$process; Stamp=(Board-Stamp $path)
            Output=$process.StandardOutput.ReadToEndAsync()
            Error=$process.StandardError.ReadToEndAsync()
            Clock=[Diagnostics.Stopwatch]::StartNew()
        }
        Show-BoardVersion $path '查詢中…' ''
    } catch {
        if ($process) { $process.Dispose() }
        Show-BoardVersion $path '無法查詢' $_.Exception.Message
        $info.AppendText("版本查詢：$path；" + $_.Exception.Message + [Environment]::NewLine)
    }
})
$recheck.Add_Click({ Restart-VersionChecks })
$release.Add_SelectedIndexChanged({ Restart-VersionChecks })
$pickExe.Add_Click({ Restart-VersionChecks })
$form.Add_FormClosed({
    $versionTimer.Stop()
    $versionTimer.Dispose()
    if ($script:versionProbe) {
        try {
            if (!$script:versionProbe.Process.HasExited) { $script:versionProbe.Process.Kill() }
        } finally { $script:versionProbe.Process.Dispose() }
    }
    $versionTip.Dispose()
})
