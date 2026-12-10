$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$base = $PSScriptRoot
$form = New-Object Windows.Forms.Form
$form.Text = 'IPC-2581 疊圖比對  v49.7｜正式版'
$form.ClientSize = New-Object Drawing.Size(840,753)
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Microsoft JhengHei UI',10)
function Control($type,$caption,$x,$y,$w,$h) {
    $c = New-Object ("Windows.Forms." + $type)
    $c.Text = $caption
    $c.SetBounds($x,($y + 45),$w,$h)
    $form.Controls.Add($c)
    return $c
}
$siHeader = New-Object Windows.Forms.TableLayoutPanel
$siHeader.SetBounds(16,143,808,38)
$siHeader.ColumnCount = 3
$siHeader.RowCount = 1
$siHeader.GrowStyle = 'FixedSize'
$null = $siHeader.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100)))
foreach ($width in @(126,112)) {
    $null = $siHeader.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute',$width)))
}
$siHint = New-Object Windows.Forms.Label
$siHint.Text = 'SI 提供之 BRD　可拖入多張，標籤可選填，例如 DDR／PCIe／NAND'
$siHint.TextAlign = 'MiddleLeft'
$siHint.AutoEllipsis = $true
$siHint.Dock = 'Fill'
$siHeader.Controls.Add($siHint,0,0)
$add = New-Object Windows.Forms.Button
$add.Text = '加入 SI 板'
$remove = New-Object Windows.Forms.Button
$remove.Text = '移除選取'
foreach ($button in @($add,$remove)) {
    $button.Dock = 'Fill'
    $button.Margin = New-Object Windows.Forms.Padding(4,1,1,1)
    $button.UseVisualStyleBackColor = $true
}
$siHeader.Controls.Add($add,1,0)
$siHeader.Controls.Add($remove,2,0)
$form.Controls.Add($siHeader)
$grid = Control DataGridView '' 16 138 808 145
$grid.AllowUserToAddRows = $false
$grid.RowHeadersVisible = $false
$grid.AllowDrop = $true
$grid.SelectionMode = 'FullRowSelect'
$null = $grid.Columns.Add('source','SI 提供之 BRD（完整路徑）')
$null = $grid.Columns.Add('label','標籤（選填）')
$grid.Columns[0].ReadOnly = $true
$grid.Columns[0].AutoSizeMode = 'Fill'
$grid.Columns[1].Width = 100
$null = $grid.Columns.Add('boardVersion','BRD 版本／預檢結果')
$grid.Columns[2].ReadOnly = $true
$grid.Columns[2].Width = 260
$finalVersion = Control Label 'Final BRD 版本：尚未加入' 16 69 690 24
$finalVersion.AutoEllipsis = $true
$versionTip = New-Object Windows.Forms.ToolTip
$recheck = Control Button '重查版本' 718 66 106 30
$grid.EditMode = 'EditOnEnter'
$null = Control Label 'Final BRD　拖入準備出 Gerber 的板檔' 16 4 808 24
$final = Control TextBox '' 16 35 566 32
$final.ReadOnly = $true
$final.AllowDrop = $true
$browse = Control Button '瀏覽 Final' 592 31 112 36
$removeFinal = Control Button '移除 Final' 712 31 112 36
foreach ($button in @($browse,$removeFinal,$recheck)) {
    $button.UseVisualStyleBackColor = $true
    $button.TextAlign = 'MiddleCenter'
}
$removeFinal.Enabled = $false
$versionTip.SetToolTip($removeFinal,'清除所選 Final，不刪除原始 BRD 檔案。')
$run = Control Button '開始疊圖' 16 295 140 39
$folder = Control Button '開啟輸出資料夾' 166 295 154 39
$open = Control Button '開啟最近結果' 330 295 144 39
$open.Enabled = $false
$diag = Control Button '開啟工作紀錄' 484 295 146 39
$diag.Enabled = $false
$stop = Control Button '停止本批次' 640 295 148 39
$stop.Enabled = $false
$stop.Add_Click({
    if (Ask-Inline '停止本批次？' '將停止後續作業，並關閉這次工具啟動的 Allegro。已完成的成品會保留，未完成的工作資料會保留供排查。' '確定停止' '繼續執行') {
        $script:cancelled = $true
        $stop.Enabled = $false
        Note '正在停止本批次。'
    }
})
$keepFront = Control CheckBox '執行時工具視窗置頂' 16 340 330 32
$keepFront.Checked = $true
$keepFront.Add_CheckedChanged({
    $form.TopMost = [bool]($script:busy -and $keepFront.Checked)
})
# Active for the full private Editor session, including the first anchor open.
$upgradeTimer = New-Object Windows.Forms.Timer
$upgradeTimer.Interval = 150
$script:upgradeWindow = $null
try {
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes
    Add-Type -AssemblyName WindowsBase
    $uiaReferences = @('System.dll','System.Core.dll',[System.Windows.Automation.AutomationElement].Assembly.Location,[System.Windows.Automation.AutomationPattern].Assembly.Location,[System.Windows.Rect].Assembly.Location)
    Add-Type -Path (Join-Path $base 'UpgradeWindow.cs') -ReferencedAssemblies $uiaReferences
    $script:upgradeWindow = New-Object OverlayUpgradeWindow
} catch {
    $script:upgradeLoadError = $_.Exception.Message
}
$upgradeTimer.Add_Tick({
    if ($script:upgradePolling -or $script:cancelled -or !$script:upgradeWindow -or !$script:session) { return }
    $script:upgradePolling = $true
    try {
        if (!$script:session.HasExited) {
            foreach ($message in $script:upgradeWindow.Poll($script:session.Id,$script:runRelease)) {
                $entry = '[' + (Get-Date -Format 'HH:mm:ss') + '] ' + $message + [Environment]::NewLine
                $info.AppendText($entry)
                if ($script:batch) { [IO.File]::AppendAllText((Join-Path $script:batch 'upgrade_dialog.log'),$entry,[Text.Encoding]::UTF8) }
            }
        }
    } catch {
        $upgradeTimer.Stop()
        try { $script:upgradeWindow.Restore($script:runRelease) } catch {}
        $info.AppendText('升版確認自動處理停止，請查看 Allegro 視窗：' + $_.Exception.Message + [Environment]::NewLine)
    } finally { $script:upgradePolling = $false }
})
$form.Add_FormClosed({
    $upgradeTimer.Stop()
    if ($script:upgradeWindow) { $script:upgradeWindow.Restore($script:runRelease) }
    $upgradeTimer.Dispose()
})
$directSi = Control CheckBox '優先免開 SI（新檔可用；檢查未通過改用原流程）' 16 370 808 24
$directSi.Checked = $true
$compareSi = Control CheckBox '與原流程對照（診斷用；會開 SI、核對銅層／鑽孔）' 16 396 808 24
$compareSi.Checked = $false
$directSi.Visible = $false
$compareSi.Visible = $false
$flowHint = Control Label '自動優先免開 SI；未通過改用原流程。執行 17.2 時使用原流程。' 16 370 808 48
$advanced = Control Button '進階診斷 ▾' 670 340 154 30
$advanced.Add_Click({
    $expanded = !$directSi.Visible
    $directSi.Visible = $expanded
    $compareSi.Visible = $expanded
    $flowHint.Visible = !$expanded
    $advanced.Text = if ($expanded) { '收合進階診斷 ▴' } else { '進階診斷 ▾' }
})

function Update-FlowHint {
    if (!$directSi.Checked) { $flowHint.Text = '本次使用原流程（已在進階診斷關閉優先免開 SI）。' }
    elseif ($compareSi.Checked) { $flowHint.Text = '本次已啟用原流程對照：會開 SI，成品使用原流程 XML。' }
    else { $flowHint.Text = '自動優先免開 SI；未通過改用原流程。執行 17.2 時使用原流程。' }
}
$directSi.Add_CheckedChanged({ $compareSi.Enabled=$directSi.Checked -and !$script:busy; Update-FlowHint })
$compareSi.Add_CheckedChanged({ Update-FlowHint })
$progress = Control ProgressBar '' 16 430 808 14
$info = Control TextBox '' 16 455 808 212
$info.Multiline = $true
$info.ScrollBars = 'Vertical'
$info.ReadOnly = $true
$versionLabel = Control Label 'Allegro 執行版本' 16 0 132 25
$release = Control ComboBox '' 150 -36 87 28
$release.DropDownStyle = 'DropDownList'
$release.Items.AddRange([object[]]@('17.2','17.4','24.1','25.1'))
$release.SelectedItem = '17.4'
$exePath = Control TextBox '' 249 -35 468 28
$exePath.ReadOnly = $true
$pickExe = Control Button '指定程式' 724 -37 100 31
# Explicit positive coordinates keep the version row inside the client area.
$versionLabel.SetBounds(16,13,132,25)
$release.SetBounds(150,9,87,28)
$exePath.SetBounds(249,10,468,28)
$pickExe.SetBounds(724,8,100,31)
foreach ($control in @($versionLabel,$release,$exePath,$pickExe)) { $control.BringToFront() }
$script:installations = @{}
$script:busy = $false
function Note($msg) {
    $info.AppendText(("[{0:HH:mm:ss}] {1}" -f (Get-Date),$msg) + [Environment]::NewLine)
    [Windows.Forms.Application]::DoEvents()
}
function Refresh-State {
    if ($script:inlinePending) { return }
    $valid = ($grid.Rows.Count -gt 0) -and ($final.Text.Length -gt 0)
    foreach ($row in $grid.Rows) {
        $value = [string]$row.Cells[1].Value
        if ($grid.IsCurrentCellInEditMode -and $grid.CurrentCell -eq $row.Cells[1] -and $grid.EditingControl) {
            $value = $grid.EditingControl.Text
        }
        if ($row.Cells[0].Value -eq $final.Text) { $valid = $false }
    }
    if ($script:versionChecksReady -and @(Version-Blockers).Count) { $valid = $false }
    $run.Enabled = $valid -and !$script:busy -and !$script:inlinePending
    $folder.Enabled = $final.Text.Length -gt 0
    $removeFinal.Enabled = ($final.Text.Length -gt 0) -and !$script:busy -and !$script:inlinePending
}
$tagChanged = [EventHandler]{ Refresh-State }
$grid.Add_EditingControlShowing({param($sender,$e)
    $e.Control.remove_TextChanged($tagChanged)
    $e.Control.add_TextChanged($tagChanged)
})
$grid.Add_CellValueChanged({ Refresh-State })
$grid.Add_CellEndEdit({ Refresh-State })
$grid.Add_RowsRemoved({ Refresh-State })
function Clear-FinalSelection {
    if ($script:busy -or $script:inlinePending -or !$final.Text) { return }
    $previous=$final.Text
    $final.Text=''
    $finalVersion.Text='Final BRD 版本：尚未加入'
    $versionTip.SetToolTip($finalVersion,'')
    # A board can also be an SI row; retain that row's cache and pending query.
    if (!(@($grid.Rows | ForEach-Object { [string]$_.Cells[0].Value }) -contains $previous)) {
        Remove-BoardVersionRequest $previous
    }
    Refresh-State
}
function Open-WorkFolder([string]$path) {
    if ([string]::IsNullOrWhiteSpace($path)) { return }
    try { Invoke-Item -LiteralPath $path -ErrorAction Stop }
    catch { Note ('無法開啟資料夾：' + $_.Exception.Message) }
}
function Accept-Files($paths,$isFinal) {
    if ($script:busy) { return }
    if ($isFinal -and @($paths).Count -ne 1) { Note 'Final BRD 每次只能放一張。'; return }
    foreach ($p in $paths) {
        if ([IO.Path]::GetExtension($p) -ine '.brd' -or ![IO.File]::Exists($p)) { Note "略過非 BRD 檔案：$p"; continue }
        $p = [IO.Path]::GetFullPath($p)
        if ($isFinal) { $final.Text = $p; Queue-BoardVersion $p }
        elseif (!(@($grid.Rows | ForEach-Object { $_.Cells[0].Value }) -contains $p)) {
            $null = $grid.Rows.Add($p,'','等待查詢')
            Queue-BoardVersion $p
        }
    }
    if (@($grid.Rows | ForEach-Object { $_.Cells[0].Value }) -contains $final.Text) { Note 'SI 與 Final 選到同一份檔案，請更換。' }
    Refresh-State
}
foreach ($control in @($grid,$final)) {
    $control.Add_DragEnter({param($s,$e)
        if ($e.Data.GetDataPresent('FileDrop')) { $e.Effect = 'Copy' }
    })
    $control.Add_DragDrop({param($s,$e) Accept-Files ($e.Data.GetData('FileDrop')) ($s -eq $final)})
}
function Choose($isFinal) {
    $d = New-Object Windows.Forms.OpenFileDialog
    $d.Filter = 'Allegro BRD (*.brd)|*.brd'
    $d.Multiselect = !$isFinal
    if ($d.ShowDialog($form) -eq 'OK') { Accept-Files $d.FileNames $isFinal }
    $d.Dispose()
}
$add.Add_Click({ Choose $false })
$browse.Add_Click({ Choose $true })
$removeFinal.Add_Click({ Clear-FinalSelection })
$remove.Add_Click({ foreach ($r in @($grid.SelectedRows)) { $grid.Rows.Remove($r) }; Refresh-State })
$folder.Add_Click({ Open-WorkFolder ([IO.Path]::GetDirectoryName($final.Text)) })
$open.Add_Click({
    try {
        Assert-Release $script:resultEditor $script:resultRelease
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $script:resultEditor
        $psi.UseShellExecute = $false
        $psi.WorkingDirectory = [IO.Path]::GetDirectoryName($script:result)
        $psi.Arguments = '"' + $script:result + '"'
        Set-CadenceEnvironment $psi $script:resultEditor
        [void][Diagnostics.Process]::Start($psi)
    } catch { Note $_.Exception.Message }
})
$diag.Add_Click({ Open-WorkFolder $script:batch })
$form.Add_FormClosing({param($s,$e) if ($script:busy) { $e.Cancel = $true }})
function Assert-Release($path,$expected,$deferEmptyExporter = $false) {
    if (!$path -or !(Test-Path -LiteralPath $path -PathType Leaf)) { throw "找不到 $expected 的程式：$path" }
    $v = [Diagnostics.FileVersionInfo]::GetVersionInfo($path)
    if ($deferEmptyExporter -and [string]::IsNullOrWhiteSpace($v.ProductVersion) -and [string]::IsNullOrWhiteSpace($v.FileVersion)) {
        Note "同目錄的 $([IO.Path]::GetFileName($path)) 無版本欄位，執行後將依本次 log 確認 $expected。"
        return
    }
    $versions = @()
    foreach ($value in @($v.ProductVersion,$v.FileVersion)) {
        if ($value -match '^\s*(?:v\s*)?(\d+)\.(\d+)(?=[^0-9]|$)') {
            $versions += "$($Matches[1]).$([int]$Matches[2])"
        }
    }
    if (!$versions.Count -or @($versions | Where-Object { $_ -ne $expected }).Count) {
        throw "無法確認所選版本 $expected。程式：$path；產品版本：$($v.ProductVersion)；檔案版本：$($v.FileVersion)。"
    }
}
function Show-Installation {
    $v = [string]$release.SelectedItem
    if (!$script:installations.ContainsKey($v)) {
        $candidates = @()
        if ($env:CDSROOT) {
            $candidates += Join-Path $env:CDSROOT 'tools\bin\allegro.exe'
            $candidates += Join-Path $env:CDSROOT 'tools\pcb\bin\allegro.exe'
        }
        foreach ($dir in @("SPB_$v","SPB$v","SPB_$($v.Replace('.',''))","SPB$($v.Replace('.',''))")) {
            $candidates += "C:\Cadence\$dir\tools\bin\allegro.exe"
            $candidates += "C:\Cadence\$dir\tools\pcb\bin\allegro.exe"
        }
        $candidates += @(Get-Command allegro.exe -All -CommandType Application -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
        foreach ($p in $candidates) {
            try { Assert-Release $p $v; $script:installations[$v]=$p; break } catch { continue }
        }
    }
    if ($script:installations.ContainsKey($v)) { $exePath.Text = $script:installations[$v] }
    else { $exePath.Text = "尚未找到 $v，請按「指定程式」" }
}
$release.Add_SelectedIndexChanged({ Show-Installation })
$pickExe.Add_Click({
    $d = New-Object Windows.Forms.OpenFileDialog
    $v = [string]$release.SelectedItem
    $d.Title = "指定 Allegro $v 的 allegro.exe"
    $d.Filter = 'Allegro Editor|allegro.exe'
    try {
        if ($d.ShowDialog($form) -eq 'OK') {
            if ([IO.Path]::GetFileName($d.FileName) -ine 'allegro.exe') { throw '請選擇 allegro.exe。' }
            Assert-Release $d.FileName $v
            $script:installations[$v] = $d.FileName
            Show-Installation
        }
    } catch { Note $_.Exception.Message } finally { $d.Dispose() }
})
function Set-CadenceEnvironment($psi,$editor) {
    $bin = [IO.Path]::GetDirectoryName($editor)
    $tools = [IO.Directory]::GetParent($bin)
    if ($tools.Name -ieq 'pcb') { $tools = $tools.Parent }
    if ($tools.Name -ine 'tools' -or [IO.Path]::GetFileName($bin) -ine 'bin') {
        throw "無法從 Editor 路徑確認 Cadence 安裝根目錄：$editor"
    }
    $root = $tools.Parent.FullName
    $psi.EnvironmentVariables['CDSROOT'] = $root
    $psi.EnvironmentVariables['PATH'] = "$bin;$root\tools\bin;$root\tools\pcb\bin;" + $env:PATH
}
function Check-LogRelease($content,$stage) {
    $pattern = '(?im)^\s*\(\s*Software Version\s*:\s*' + [regex]::Escape($script:runRelease) + '(?![0-9])'
    if ($content -notmatch $pattern) { throw "$stage 紀錄無法確認為 $script:runRelease 版，已停止交付結果。請查看工作紀錄。" }
}
function Launch($exe,$arguments,$hide) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = $arguments
    $psi.WorkingDirectory = $script:job
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $hide
    Add-Content -LiteralPath (Join-Path $script:job 'commands.txt') -Value "$exe $arguments"
    Set-CadenceEnvironment $psi $script:editor
    $p = [Diagnostics.Process]::Start($psi)
    try {
        while (!$p.WaitForExit(150)) {
            [Windows.Forms.Application]::DoEvents()
            if ($script:cancelled) { $p.Kill(); $p.WaitForExit(); throw '已停止匯出。' }
        }
        if ($p.ExitCode -ne 0) { throw ("Cadence 結束碼 {0}，請查看工作紀錄。" -f $p.ExitCode) }
    } finally { $p.Dispose() }
}
function JobPath($name) { Join-Path $script:job $name }
function TextFile($name) { [IO.File]::ReadAllText((JobPath $name),[Text.Encoding]::Default) }

# Only called with the current dedicated Editor still available for exit checks.
function Clear-CompletedWork {
    try {
        if ($script:sessionForcedStop -or !$script:session -or !$script:session.HasExited -or $script:session.ExitCode -ne 0) {
            Note 'Editor 尚未正常結束，保留本次完整工作資料。'
            return
        }
        $freed = [long]0
        $cleaned = 0
        foreach ($item in $script:completedWork) {
            if ($item.Batch -ne $script:batch) { continue }
            $report = Join-Path $item.Job 'cleanup.log'
            try {
                # Recheck the external deliverable immediately before deleting any work files.
                if (!(Test-Path -LiteralPath $item.Output -PathType Leaf) -or
                    (Get-FileHash -LiteralPath $item.Output -Algorithm SHA256 -ErrorAction Stop).Hash -ne $item.Hash) {
                    throw '正式成品不存在或內容已變更，保留工作副本。'
                }
                if (!(Test-Path -LiteralPath (Join-Path $item.Job 'job_finished') -PathType Leaf)) {
                    throw '缺少 Editor 完成標記，保留工作副本。'
                }
                [IO.File]::AppendAllText($report,("Verified output: " + $item.Output + [Environment]::NewLine + "SHA256: " + $item.Hash + [Environment]::NewLine))
                # Exact generated filenames only; never recursive or extension-wide deletion.
                foreach ($name in @('source.brd','source_prepared.brd','target.brd','target_clean.brd','imported.brd','overlay_saved.brd','source.xml','fast_si\source.xml','fast_si\source.cvg','mapping_probe\source.xml')) {
                    $path = Join-Path $item.Job $name
                    if ($name -in @('source.xml','fast_si\source.xml','mapping_probe\source.xml') -and
                        ((Test-Path -LiteralPath (Join-Path $item.Job 'mapping_probe\keep_xml') -PathType Leaf) -or
                         (Test-Path -LiteralPath (Join-Path $item.Job 'fast_si\keep_xml') -PathType Leaf))) {
                        [IO.File]::AppendAllText($report,("Kept diagnostic XML: $name" + [Environment]::NewLine))
                        continue
                    }
                    if (Test-Path -LiteralPath $path -PathType Leaf) {
                        $file = Get-Item -LiteralPath $path -ErrorAction Stop
                        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "跳過連結檔案：$name" }
                        $size = $file.Length
                        Remove-Item -LiteralPath $path -ErrorAction Stop
                        $freed += $size
                        [IO.File]::AppendAllText($report,("Removed: $name; bytes=$size" + [Environment]::NewLine))
                    }
                }
                $cleaned++
            } catch { Note ("暫存清理略過或未完成：" + $_.Exception.Message) }
        }
        # Keep the shared anchor if any job is failed, incomplete, or not safely cleaned.
        $jobs = @(Get-ChildItem -LiteralPath $script:batch -Directory | Where-Object { $_.Name -match '^SI_[0-9]+$' })
        if ($jobs.Count -gt 0 -and $cleaned -eq $jobs.Count) {
            $anchor = Join-Path $script:batch 'anchor.brd'
            if (Test-Path -LiteralPath $anchor -PathType Leaf) {
                $file = Get-Item -LiteralPath $anchor -ErrorAction Stop
                if (!($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    $size = $file.Length
                    Remove-Item -LiteralPath $anchor -ErrorAction Stop
                    $freed += $size
                }
            }
        }
        $summary = '工作暫存清理：釋放 {0:N1} MB；保留 log、腳本與檢查紀錄。' -f ($freed / 1MB)
        [IO.File]::AppendAllText((Join-Path $script:batch 'cleanup.log'),($summary + [Environment]::NewLine))
        Note $summary
    } catch { Note ('暫存清理未完成，剩餘資料保留：' + $_.Exception.Message) }
}

function Flush-UpgradeMessages {
    if (!$script:upgradeWindow -or !$script:batch) { return }
    try {
        foreach ($message in $script:upgradeWindow.Drain()) {
            $entry = '[' + (Get-Date -Format 'HH:mm:ss') + '] ' + $message + [Environment]::NewLine
            $info.AppendText($entry)
            [IO.File]::AppendAllText((Join-Path $script:batch 'upgrade_dialog.log'),$entry,[Text.Encoding]::UTF8)
        }
    } catch { $info.AppendText('補記升版訊息失敗：' + $_.Exception.Message + [Environment]::NewLine) }
}
function Get-EditorStage {
    if (!$script:job) { return '尚未建立工作階段' }
    foreach ($pair in @(
        @('job_finished','該張完成，等待切換或退出'),
        @('delivered','成品已交付，等待 Editor 完成標記'),
        @('imported','重開驗證完成，等待交付'),
        @('reopen_started','重開成品與顏色驗證'),
        @('save_finished','成品另存完成，切回工作板'),
        @('save_started','成品另存'),
        @('imported_open_started','開啟命令列匯入結果'),
        @('import.go','命令列匯入完成，等待 Editor'),
        @('checked','SI 準備完成，匯出／命令列匯入'),
        @('target_open_started','開啟 Final 副本／擷取顏色／釋放板檔'),
        @('source_skipped','SI 已直接匯出，等待 Final 處理'),
        @('source.open','SI Film 檢查與儲存'),
        @('source_open_started','第一階段：開啟 SI 副本'),
        @('job_ready','等待 SI 副本準備'))) {
        if (Test-Path -LiteralPath (JobPath $pair[0])) { return $pair[1] }
    }
    return 'Editor 啟動／初始板檔開啟'
}
function Write-EditorDiagnostic([string]$reason,[string]$name='editor_failure.json') {
    if (!$script:batch -or !(Test-Path -LiteralPath $script:batch -PathType Container)) { return }
    try {
        Flush-UpgradeMessages
        $code = $null; $hex = $null; $alive = $null; $editorPid = $null
        if ($script:session) {
            $editorPid = $script:session.Id
            $alive = !$script:session.HasExited
            if (!$alive) {
                $code = [int]$script:session.ExitCode
                $hex = '0x{0:X8}' -f [BitConverter]::ToUInt32([BitConverter]::GetBytes($code),0)
            }
        }
        $markers = @()
        if ($script:job -and (Test-Path -LiteralPath $script:job -PathType Container)) {
            $markers = @(Get-ChildItem -LiteralPath $script:job -File | Where-Object { $_.Length -eq 0 } | Select-Object -ExpandProperty Name)
        }
        $dumpFiles = @(Get-ChildItem -LiteralPath $script:batch -Filter '*.dmp' -File -Recurse | ForEach-Object {
            [pscustomobject]@{ Path=[string]$_.FullName; Bytes=[long]$_.Length; LastWriteUtc=$_.LastWriteTimeUtc.ToString('o') }
        })
        $api = Join-Path $script:batch 'api_operations.log'
        # Windows PowerShell 5.1 Get-Content adds provider metadata to strings.
        # Use plain CLR strings so JSON does not serialize PSDrive/Provider/assemblies.
        $apiTail = New-Object 'Collections.Generic.Queue[string]'
        if (Test-Path -LiteralPath $api -PathType Leaf) {
            $apiReader = New-Object IO.StreamReader($api,[Text.Encoding]::UTF8,$true)
            try {
                while (!$apiReader.EndOfStream) {
                    [string]$apiLine = $apiReader.ReadLine()
                    if ($apiLine.Length -gt 2048) { $apiLine = $apiLine.Substring(0,2048) }
                    $apiTail.Enqueue($apiLine)
                    if ($apiTail.Count -gt 12) { [void]$apiTail.Dequeue() }
                }
            } finally { $apiReader.Dispose() }
        }
        [pscustomobject]@{
            ToolVersion='49.7'; PreferVerifiedSi=[bool]$script:siDirectEnabled; CompareWithBaseline=[bool]$script:siCompareEnabled; TimeUtc=[DateTime]::UtcNow.ToString('o'); Reason=$reason
            Stage=(Get-EditorStage); Job=$script:job; Editor=$script:editor; SelectedRelease=$script:runRelease
            ProcessId=$editorPid; Alive=$alive; ExitCode=$code; ExitCodeHex=$hex
            ForcedAfterDelivery=[bool]$script:sessionForcedStop; Markers=$markers; Dumps=$dumpFiles; ApiTail=$apiTail.ToArray()
        } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $script:batch $name) -Encoding UTF8
    } catch { $info.AppendText('補記診斷失敗：' + $_.Exception.Message + [Environment]::NewLine) }
}
function Assert-SessionDelivered {
    $items = @($script:completedWork | Where-Object { $_.Batch -eq $script:batch })
    $jobs = @(Get-ChildItem -LiteralPath $script:batch -Directory | Where-Object { $_.Name -match '^SI_[0-9]+$' })
    if (!$items.Count -or $items.Count -ne $jobs.Count) { throw '本次 Editor 尚有未交付項目，不能視為正常完成。' }
    foreach ($item in $items) {
        foreach ($marker in @('imported','delivered','job_finished')) {
            if (!(Test-Path -LiteralPath (Join-Path $item.Job $marker) -PathType Leaf)) { throw "缺少 $marker 完成標記，保留工作資料。" }
        }
        if (!(Test-Path -LiteralPath $item.Output -PathType Leaf) -or
            (Get-FileHash -LiteralPath $item.Output -Algorithm SHA256).Hash -ne $item.Hash) {
            throw '成品缺少或內容已變更，停止後續處理並保留工作副本。'
        }
    }
}
function Close-CompletedEditor {
    if (!$script:session) { return }
    Note '成品已交付，等待本次專用 Allegro 正常退出（上限 30 秒）。'
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (!$script:session.WaitForExit(150)) {
        [Windows.Forms.Application]::DoEvents()
        if ($script:cancelled) { throw '已停止等候關閉 Editor。' }
        if ($clock.Elapsed.TotalSeconds -ge 30) {
            Write-EditorDiagnostic 'Editor 未在交付後 30 秒內退出' 'editor_shutdown_timeout.json'
            Assert-SessionDelivered
            # Only the Process object returned by this tool's Start is terminated.
            Note '成品與完成標記已重新核對；專用 Allegro 退出逾時，將結束該程序並保留工作資料。'
            if (!$script:session.HasExited) {
                $script:sessionForcedStop = $true
                $script:session.Kill()
            }
            if (!$script:session.WaitForExit(5000)) { throw '專用 Allegro 仍未結束，停止後續執行。' }
            break
        }
    }
    Assert-SessionDelivered
    $code = $script:session.ExitCode
    Write-EditorDiagnostic '成品交付後 Editor 結束' 'editor_exit_status.json'
    [IO.File]::AppendAllText((Join-Path $script:batch 'editor_exit.log'),("Completed output; ExitCode=$code; ForcedAfterDelivery=$script:sessionForcedStop" + [Environment]::NewLine))
    if ($script:sessionForcedStop -or $code -ne 0) {
        Note "成品已交付；Editor 非正常退出（ExitCode=$code），完整工作資料保留。"
    } else { Note '本次專用 Allegro 已正常退出。' }
    Clear-CompletedWork
    $upgradeTimer.Stop()
    if ($script:upgradeWindow) { $script:upgradeWindow.Restore($script:runRelease) }
    $script:session.Dispose()
    $script:session = $null
}
function Start-BatchEditor($count,$first=1) {
    $script:sessionForcedStop = $false
    $script:batch = Join-Path ([IO.Path]::GetDirectoryName($final.Text)) ('IPC2581_work\' + [Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($script:batch)
    $script:job = $script:batch
    $diag.Enabled = $true
    Copy-Item -LiteralPath (Join-Path $base 'overlay.il') -Destination $script:batch
    [IO.File]::Copy($final.Text,(Join-Path $script:batch 'anchor.brd'))
    $lines = New-Object 'Collections.Generic.List[string]'
    $lines.Add("version $script:runRelease")
    $lines.Add('setwindow pcb')
    # v49.5: full path from the Editor's working folder. A bare name is looked up
    # through the SKILL path, which on some PCs does not include the current folder.
    $lines.Add('skill load(strcat(getWorkingDir() "/overlay.il"))')
    $lines.Add('skill unless(isCallable(quote(ovMark)) let((p) p=outfile(strcat(getWorkingDir() "/overlay_load_failed.txt")) when(p fprintf(p "%L\n" getSkillPath()) close(p))))')
    $lines.Add('skill ovRoot=getWorkingDir()')
    for ($i=$first; $i -le $count; $i++) {
        $sub = 'SI_{0:D3}' -f $i
        [void][IO.Directory]::CreateDirectory((Join-Path $script:batch $sub))
        $lines.Add(('skill ovJob=strcat(ovRoot "/{0}")' -f $sub))
        foreach ($line in @(
            'skill ovMark("job_ready")','skill ovWait("source.go")',
            'skill ovPrepareSource()',
            'skill ovMark("target_open_started")',
            'skill unless(errset(ovOpen("target.brd") t) ovStop("Cannot identify target.brd"))',
            'skill ovManufacturing("before.txt")',
            'skill ovClearOldIpc()',
            'skill unless(errset(ovCaptureColors() t) ovStop("Cannot capture Final colors"))',
            'skill ovAnchor()',
            'skill ovMark("target_released")',
            'skill ovMark("checked")',
            'skill ovWait("import.go")',
            'skill ovMark("imported_open_started")',
            'skill unless(errset(ovOpen("imported.brd") t) ovStop("Cannot open batch import output"))',
            'skill ovManufacturing("after.txt")',
            'skill unless(errset(ovApplyYellow() t) ovStop("Cannot apply IPC yellow"))',
            'skill ovMark("save_started")','skill ovSaveOverlay()','skill ovMark("save_finished")','skill ovAnchor()',
            'skill ovMark("reopen_started")','skill ovOpen("overlay_saved.brd")','skill ovManufacturing("reopened.txt")',
            'skill unless(errset(ovVerifyColors() t) ovStop("Cannot verify saved colors"))',
            'skill ovMark("imported")',
            'skill ovWait("delivered")','skill ovMark("job_finished")')) { $lines.Add($line) }
    }
    $lines.Add('skill ovMark("editor_exit_requested")')
    $lines.Add('exit')
    [IO.File]::WriteAllLines((Join-Path $script:batch 'batch.scr'),$lines.ToArray(),[Text.Encoding]::ASCII)
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $script:editor
    $psi.CreateNoWindow = $true
    $psi.Arguments = '-s batch.scr anchor.brd'
    $psi.WorkingDirectory = $script:batch
    $psi.UseShellExecute = $false
    Set-CadenceEnvironment $psi $script:editor
    # Retain the selected installation template; native Film records supply mapping names.
    $mappingTemplate = Join-Path $psi.EnvironmentVariables['CDSROOT'] 'share\pcb\text\IPC2581_LayerMappingCfg.txt'
    if (Test-Path -LiteralPath $mappingTemplate -PathType Leaf) {
        try { Copy-Item -LiteralPath $mappingTemplate -Destination (Join-Path $script:batch 'installed_LayerMappingCfg.txt') -ErrorAction Stop }
        catch { Note '未能收集 Layer Mapping 範本；本次仍使用原 SI 檢查流程。' }
    }
    $versionInfo = [Diagnostics.FileVersionInfo]::GetVersionInfo($script:editor)
    [pscustomobject]@{
        ToolVersion='49.7'; PreferVerifiedSi=[bool]$script:siDirectEnabled; CompareWithBaseline=[bool]$script:siCompareEnabled; SelectedRelease=$script:runRelease; Editor=$script:editor
        ProductVersion=$versionInfo.ProductVersion; FileVersion=$versionInfo.FileVersion
        CDSROOT=$psi.EnvironmentVariables['CDSROOT']; Arguments=$psi.Arguments
        EditorSessionPolicy='shared_batch'; RecoveryPolicy='one_retry_before_board_open'
        FirstJob=$first; LastJob=$count; RequestCount=$script:reusePlan.RequestCount; NativeJobs=$script:reusePlan.Groups.Count; ReusedOutputs=$script:reusePlan.Aliases.Count; Final=$final.Text; StartedUtc=[DateTime]::UtcNow.ToString('o')
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $script:batch 'batch_context.json') -Encoding UTF8
    $script:session = [Diagnostics.Process]::Start($psi)
    if ($script:upgradeWindow) {
        $script:upgradeWindow = New-Object OverlayUpgradeWindow
        $upgradeTimer.Start()
        [IO.File]::WriteAllText((Join-Path $script:batch 'upgrade_dialog.log'),('Watcher PID=' + $script:session.Id + '; release=' + $script:runRelease + [Environment]::NewLine),[Text.Encoding]::UTF8)
        Note '已啟用開存檔 API 免確認測試；升版自動 Yes 保留備援，初次啟動仍可能出現提示。成品版本以所選執行版本為準。'
    } else {
        Note ('升版確認自動處理未載入，需手動回應：' + $script:upgradeLoadError)
    }
}
function Wait-Marker($marker,$stageName) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $next = 30
    while (!(Test-Path -LiteralPath (JobPath $marker))) {
        if ($script:cancelled) { throw '已取消，保留工作紀錄與先前完成的結果。' }
        if (Test-Path -LiteralPath (JobPath 'problem.ready')) {
            throw ("Allegro 工作副本操作停止：" + (TextFile 'problem.tmp').Trim())
        }
        if ((Test-Path -LiteralPath (JobPath 'ipc_found')) -and !(Test-Path -LiteralPath (JobPath 'ipc_decision'))) { Resolve-OldIpcDecision }
        if ($script:session.HasExited) {
            if (Test-Path -LiteralPath (JobPath $marker)) { break }
            $detail = Get-EditorStage
            Write-EditorDiagnostic ("等待 $marker 時 Editor 結束")
            $exitDetail = "ExitCode=$($script:session.ExitCode); job=$script:job; marker=$marker"
            [IO.File]::AppendAllText((Join-Path $script:batch 'editor_exit.log'),($exitDetail + [Environment]::NewLine))
            if (Test-Path -LiteralPath (Join-Path $script:batch 'overlay_load_failed.txt')) {
                throw "Allegro 無法載入工具的 overlay.il（批次資料夾：$script:batch）。可能是此電腦的 Allegro 啟動設定影響；$exitDetail；請提供整個批次資料夾以便排查。"
            }
            throw "Allegro 已結束：$detail。$exitDetail；請提供整個批次資料夾以便排查。"
        }
        if ($clock.Elapsed.TotalSeconds -ge $next) {
            $logPath = JobPath 'ipc2581_in.log'
            $detail = if (Test-Path -LiteralPath $logPath) {
                try { (@(Get-Content -LiteralPath $logPath -Tail 1 -ErrorAction Stop) -join '') } catch { '正在寫入 log' }
            } else { '等待 Allegro 回報。若有授權或確認視窗，請切到 Allegro 查看。' }
            Note ("{0} 已等候 {1} 秒。{2}" -f $stageName,$next,$detail)
            $next += 30
        }
        [Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
    }
}
# v49.1: the Final already has IPC reference layers. Ask once per batch.
function Resolve-OldIpcDecision {
    $names = @((TextFile 'ipc_existing.txt') -split '\r?\n' | Where-Object { $_ -ne '' })
    if ($null -eq $script:ipcClearApproved) {
        $list = (@($names | Select-Object -First 8) -join '、')
        if ($names.Count -gt 8) { $list += (' 等，共 ' + $names.Count + ' 層') }
        $message = ('Final 已有 {0} 個 IPC 參考層：{1}' -f $names.Count,$list) + [Environment]::NewLine + [Environment]::NewLine +
            '是否刪除這些舊的 IPC 參考層後重新疊圖？' + [Environment]::NewLine +
            '只在工作副本上刪除，原始 Final 不會被修改；成品另存新檔。本批次後續 SI 沿用此選擇。'
        $script:ipcClearApproved = [bool](Ask-Inline 'Final 已有 IPC 參考層' $message '刪除舊層並重疊' '停止')
    }
    if ($script:ipcClearApproved) {
        Signal 'ipc_clear.go'
        Note ('將在 Final 工作副本刪除 {0} 個舊 IPC 參考層後重新疊圖。' -f $names.Count)
    }
    Signal 'ipc_decision'
    if (!$script:ipcClearApproved) { throw 'Final 原先已有 IPC 參考層，已選擇不覆蓋；請選擇尚未疊圖的 Final BRD。' }
}
function Signal($marker) { if ($script:cancelled) { throw '已取消本批次。' }; [IO.File]::WriteAllText((JobPath $marker),'') }
function Measure-Step([string]$step,[scriptblock]$action) {
    $started = [DateTime]::UtcNow.ToString('o')
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $status = 'failed'
    try { & $action; $status = 'completed' }
    finally {
        $clock.Stop()
        try {
            $line = [pscustomobject]@{ Step=$step; Status=$status; StartedUtc=$started; ElapsedMs=$clock.ElapsedMilliseconds }
            $line | ConvertTo-Json -Compress | Add-Content -LiteralPath (JobPath 'timings.jsonl') -Encoding UTF8
            Note ('階段耗時：{0}，{1:N2} 秒（{2}）' -f $step,$clock.Elapsed.TotalSeconds,$status)
        } catch { $info.AppendText('階段計時紀錄失敗：' + $_.Exception.Message + [Environment]::NewLine) }
    }
}
function Feature-Names($xml) {
    $script:lastXmlFacts = $null
    if (!$script:xmlScannerAttempted) {
        $script:xmlScannerAttempted = $true
        $script:xmlScannerReady = $false
        try {
            Add-Type -Path (Join-Path $base 'XmlFeatureScanner.cs') -ReferencedAssemblies @('System.dll','System.Core.dll','System.Xml.dll')
            [OverlayXmlFeatureScanner]::SelfTest()
            $script:xmlScannerReady = $true
            Note 'XML 編譯掃描器已啟用，完整性自我檢查通過。'
        } catch { Note ('XML 編譯掃描器未啟用，使用原掃描方式：' + $_.Exception.Message) }
    }
    if (!$script:xmlScannerReady) {
        [IO.File]::WriteAllText((JobPath 'xml_scan_backend.txt'),'PowerShell fallback',[Text.Encoding]::UTF8)
        return (Feature-NamesLegacy $xml)
    }
    [IO.File]::WriteAllText((JobPath 'xml_scan_backend.txt'),'CSharp streaming',[Text.Encoding]::UTF8)
    $scan = New-Object OverlayXmlFeatureScanner($xml)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $next = 10
    try {
        while (!$scan.IsCompleted) {
            [Windows.Forms.Application]::DoEvents()
            if ($script:cancelled) { $scan.Cancel(); throw '已停止 XML 檢查，保留工作資料。' }
            if ($script:session -and $script:session.HasExited) { $scan.Cancel(); throw 'XML 檢查期間 Editor 已結束。' }
            if ($clock.Elapsed.TotalSeconds -ge $next) {
                Note ('XML 檢查已讀取 {0:N0} 個節點，等候 {1} 秒。' -f $scan.NodesRead,$next)
                $next += 10
            }
            Start-Sleep -Milliseconds 100
        }
        if ($script:cancelled) { throw '已停止 XML 檢查。' }
        $names = @{}
        foreach ($name in $scan.GetNames()) { $names[$name] = $true }
        $script:lastXmlFacts = $scan.GetFacts()
        return $names
    } finally { $scan.Dispose() }
}
function Feature-NamesLegacy($xml) {
    $settings = New-Object Xml.XmlReaderSettings
    $settings.DtdProcessing = 'Ignore'
    $settings.XmlResolver = $null
    $reader = [Xml.XmlReader]::Create($xml,$settings)
    $names = @{}
    $current = $null
    $ticks = 0
    try {
        while ($reader.Read()) {
            $ticks++
            if (($ticks % 10000) -eq 0) { [Windows.Forms.Application]::DoEvents(); if ($script:cancelled) { throw '已停止 XML 檢查。' } }
            if ($reader.LocalName -eq 'LayerFeature') {
                $current = $null
                if ($reader.NodeType -eq 'Element' -and !$reader.IsEmptyElement) { $current = $reader.GetAttribute('layerRef') }
            } elseif ($current -and $reader.NodeType -eq 'Element' -and $reader.LocalName -in @('Pad','Line','Arc','Polyline','Contour','Text','Hole','Slot','UserSpecial','UserPrimitiveRef','StandardPrimitiveRef')) {
                $names[$current] = $true
            }
        }
    } finally { $reader.Close() }
    return $names
}
function Stage($number,$message) { $progress.Value = $script:offset + $number; Note $message }
function Overlay($si,$target,$tag) {
    $dest = [IO.Path]::GetDirectoryName($target)
    $stem = [IO.Path]::GetFileNameWithoutExtension($target) + '_final+' + [IO.Path]::GetFileNameWithoutExtension($si)
    if (![string]::IsNullOrWhiteSpace($tag)) { $stem += '_' + $tag }
    $script:job = Join-Path $script:batch ('SI_{0:D3}' -f $script:index)
    $null = [IO.Directory]::CreateDirectory($script:job)
    $diag.Enabled = $true
    Stage 0 "檢查 SI 銅層與 Film：$si"
    Wait-Marker 'job_ready' '等待下一張 SI'
    if ($script:activeInputIdentity) { Assert-ReuseIdentity (Get-ReuseInputIdentity $si $target (Get-ReuseContext)) $script:activeInputIdentity }
    [IO.File]::Copy($si,(JobPath 'source.brd'))
    [IO.File]::Copy($target,(JobPath 'target.brd'))
    foreach ($board in @('source.brd','target.brd')) { [IO.File]::SetAttributes((JobPath $board),[IO.FileAttributes]::Normal) }
    $before = (Get-FileHash -LiteralPath (JobPath 'target.brd')).Hash
    [pscustomobject]@{
        Source=$si; Final=$target; Tag=$tag; Index=$script:index
        SourceRevision=$script:boardChecks[$si].Revision; FinalRevision=$script:boardChecks[$target].Revision
    } | ConvertTo-Json | Set-Content -LiteralPath (JobPath 'job_context.json') -Encoding UTF8
    $sourceHash = (Get-FileHash -LiteralPath (JobPath 'source.brd') -Algorithm SHA256).Hash
    $attr = Join-Path ([IO.Path]::GetDirectoryName($si)) 'ipc2581_attr_config.atr'
    if (Test-Path -LiteralPath $attr -PathType Leaf) { [IO.File]::Copy($attr,(JobPath 'props.atr')) }
    if ($script:activeInputIdentity) {
        $copiedIdentity=New-ReuseIdentity $sourceHash $before (Get-SiPropertyHash) (Get-ReuseContext)
        Assert-ReuseIdentity $copiedIdentity $script:activeInputIdentity
    }
    Copy-Item -LiteralPath (Join-Path $base 'ExportProfile.json') -Destination (JobPath 'export_profile.json')
    Initialize-NonCopperRules
    $script:nonCopperXmlNames = @()
    $direct = Measure-Step 'SI 直接匯出預檢' { Try-DirectSiExport $sourceHash }
    Signal 'source.go'
    Measure-Step 'Editor SI 準備／Final 顏色擷取' { Wait-Marker 'checked' 'SI／Final 準備' }
    if (!(Test-Path -LiteralPath (JobPath 'target.open'))) { throw '未確認 Final 工作副本已開啟。' }
    if (Test-Path -LiteralPath (JobPath 'target_cleaned')) {
        if (!(Test-Path -LiteralPath (JobPath 'target_clean.brd') -PathType Leaf)) { throw '未找到清除舊 IPC 參考層後的 Final 工作副本。' }
        [IO.File]::Copy((JobPath 'target_clean.brd'),(JobPath 'target.brd'),$true)
        Note '已刪除 Final 工作副本中的舊 IPC 參考層（明細見 ipc_cleared.txt），以清除後的副本繼續匯入。'
    }
    if ($direct) {
        if (!(Test-Path -LiteralPath (JobPath 'source_skipped')) -or
            (Test-Path -LiteralPath (JobPath 'source.open')) -or
            (Test-Path -LiteralPath (JobPath 'source_open_started'))) { throw 'SI 直接匯出與 Editor 標記不一致，停止。' }
    } elseif (!(Test-Path -LiteralPath (JobPath 'source.open'))) { throw '未確認 SI 工作副本已開啟，請查看 batch.scr 與 journal。' }
    if ((TextFile 'before.txt') -match '(?im)^ipc[_-]') { throw 'Final 原先已有 IPC 參考層，請選擇尚未疊圖的 Final BRD。' }
    $report = TextFile 'layers.tsv'
    Note $report.Trim()
    if ($report -notmatch '(?m)^READY\s*$') { throw (Get-FilmReportMessage $report) }
    if (!$direct) { Read-EditorNonCopperPlan }
    if (!$direct) {
        if (!(Test-Path -LiteralPath (JobPath 'source_prepared.brd') -PathType Leaf)) { throw 'SI 修正工作副本未儲存，停止匯出。' }
        Stage 1 '匯出 SI 工作副本為 IPC2581-A'
        $argsOut = 'source_prepared.brd -o source ' + $script:siExportOptions
        $argsOut += (Get-EditorMappingArgument)
        if (Test-Path -LiteralPath (JobPath 'props.atr') -PathType Leaf) { $argsOut += ' -g props.atr' }
        Measure-Step '匯出程序' { Launch $script:exporter $argsOut $true }
    } else { Stage 1 'SI 直接匯出已通過，省略 SI Editor 開檔與另存' }
    $outLog = TextFile 'ipc2581_out.log'
    Assert-SiExportLog $outLog
    $warnings = [regex]::Matches($outLog,'(?im)^WARNING:').Count
    Note "匯出警告 $warnings 筆（詳見 ipc2581_out.log）。"
    Stage 2 '核對 XML 的每一層銅箔圖形'
    $xmls = @(Get-ChildItem -LiteralPath $script:job -Filter '*.xml')
    if ($xmls.Count -ne 1) { throw '找不到唯一的匯出 XML。' }
    if ($xmls[0].Name -ine 'source.xml') { [IO.File]::Move($xmls[0].FullName,(JobPath 'source.xml')) }
    if ($direct) {
        # Reuse only this attempt's scan, after validating the promoted bytes have not changed.
        if ((Get-FileHash -LiteralPath (JobPath 'source.xml') -Algorithm SHA256).Hash -ne $script:directXmlHash) { throw '已核對的 SI XML 發生變動，停止。' }
        $features = $script:directXmlFeatures
    } else {
        $features = Measure-Step 'XML 圖形層掃描（首張含掃描器載入）' { Feature-Names (JobPath 'source.xml') }
    }
    $maps = @([regex]::Matches($report,'(?m)^LAYER\t([^\t\r\n]+)\t([^\t\r\n]+)'))
    $missing = @()
    $seen = @{}
    foreach ($m in $maps) {
        $layer = $m.Groups[1].Value
        $film = $m.Groups[2].Value
        $hits = @(@($layer,$film) | Select-Object -Unique | Where-Object { $features.ContainsKey($_) })
        if ($hits.Count -eq 1 -and !$seen.ContainsKey($hits[0])) { $seen[$hits[0]] = $true }
        else { $missing += "$layer ($film)" }
    }
    if (!$maps.Count -or $missing.Count) { throw ('XML 缺少可唯一辨識的銅層圖形：' + ($missing -join '、')) }
    # When extracta succeeded, the repaired fallback must also cover its independent list.
    if ($script:directExpectedLayers) {
        $checkedNames = @($maps | ForEach-Object { $_.Groups[1].Value })
        $diff = @(Compare-Object @($script:directExpectedLayers | ForEach-Object { $_.Name }) $checkedNames)
        if ($diff.Count) { throw 'Editor 銅層清單與 extracta 獨立清單不符，停止匯入。' }
    }
    # v49: SolderMask / PasteMask / Silkscreen check; warnings only, never blocks copper.
    $nonCopperFacts = $script:lastXmlFacts
    if ($direct) { $nonCopperFacts = $script:directXmlFacts }
    Invoke-NonCopperXmlCheck $nonCopperFacts $features
    Invoke-SiOptionalComparison $direct $sourceHash $maps $features
    Stage 3 ("已確認 {0} 個銅層。正在匯入 Final 工作副本。" -f $maps.Count)
    Measure-Step '批次匯入及紀錄核對' { Import-FinalBatch }
    Measure-Step '匯入結果開檔、另存與重開驗證' { Wait-Marker 'imported' '批次匯入後重開與顏色驗證' }
    if ((TextFile 'before.txt') -match '(?im)^ipc[_-]') { throw 'Final 原先已有 IPC 參考層，請選擇尚未疊圖的 Final BRD。' }
    if (!(Test-Path -LiteralPath (JobPath 'overlay_saved.open'))) { throw '未確認重新開啟剛另存的疊圖副本。' }
    foreach ($file in @('after.txt','reopened.txt')) {
        $layers = @((TextFile $file) -split '\r?\n' | Where-Object { $_ -match '^ipc[_-]' } | ForEach-Object { $_.Substring(4) })
        foreach ($m in $maps) {
            if ($layers -notcontains $m.Groups[1].Value -and $layers -notcontains $m.Groups[2].Value) {
                throw ("$file 缺少 IPC 參考層：" + $m.Groups[1].Value)
            }
        }
    }
    Invoke-NonCopperImportCheck 'reopened.txt'
    $colorCheck = TextFile 'colors_verified.txt'
    if ($colorCheck -notmatch '(?m)^FINAL_COLORS_UNCHANGED\s*$' -or $colorCheck -notmatch '(?m)^IPC_YELLOW_VERIFIED\s*$') { throw '未確認 SI 參考層為黃色或 Final 原始顏色未變，停止交付。' }
    Note '已確認 SI 匯入參考層為黃色，Final 原始層色與色盤保持不變。'
    $saved = JobPath 'overlay_saved.brd'
    if ((Get-FileHash -LiteralPath $saved).Hash -eq $before) { throw '另存的 BRD 與原 Final 內容相同，停止輸出。' }
    $out = Join-Path $dest ($stem + '.brd')
    $i = 2
    while ([IO.File]::Exists($out)) { $out = Join-Path $dest ($stem + '_' + $i + '.brd'); $i++ }
    # The verified board may still be open. Copy it while the Editor waits.
    [IO.File]::Copy($saved,$out,$false)
    if ((Get-FileHash -LiteralPath $saved).Hash -ne (Get-FileHash -LiteralPath $out).Hash) {
        Remove-Item -LiteralPath $out
        throw '成品複製驗證失敗，工作副本保留。'
    }
    $script:completedWork.Add([pscustomobject]@{
        Batch=$script:batch; Job=$script:job; Output=$out
        Hash=(Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash
    })
    Save-SiCertificate
    Signal 'delivered' 
    $script:resultEditor = $script:editor
    $script:resultRelease = $script:runRelease
    $script:result = $out
    $open.Enabled = $true
    Stage 4 "完成：$out"
}
$run.Add_Click({
    if ($script:busy -or $script:inlinePending) { return }
    $blocked = @(Version-Blockers)
    if ($blocked.Count) {
        [void](Ask-Inline '請先完成版本檢查' ($blocked -join [Environment]::NewLine) '知道了' '')
        Restart-VersionChecks
        return
    }
    $script:busy = $true
    try {
        [void]$grid.EndEdit()
        foreach ($c in @($run,$add,$remove,$browse,$removeFinal,$grid,$final,$release,$pickExe,$directSi,$compareSi,$advanced)) { $c.Enabled = $false }
        foreach ($r in $grid.Rows) {
            $tag = [string]$r.Cells[1].Value
            if ([string]::IsNullOrWhiteSpace($tag)) { $tag = ''; $r.Cells[1].Value = '' }
            if ($tag.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or $tag -match '[. ]$|^ ') { throw "標籤含非法字元或首尾空白：$tag" }
        }
        $script:runRelease = [string]$release.SelectedItem
        $script:editor = $script:installations[$script:runRelease]
        if (!$script:editor) { throw "請先為 $script:runRelease 指定 allegro.exe。" }
        Assert-Release $script:editor $script:runRelease
        $watch = $null
        $script:session = $null
        $message = "執行與成品版本：Allegro $script:runRelease　｜　SI 數量：$($grid.Rows.Count) 張`r`n" +
            "Final BRD：$($final.Text)`r`n" +
            "輸出位置：$([IO.Path]::GetDirectoryName($final.Text))`r`n`r`n" +
            '僅處理工作副本，原始 SI 與 Final 不變。成品以所選執行版本儲存，不會自動降版；請確認收件人可開啟此版本。'
        if ($directSi.Checked) {
            if ($compareSi.Checked) { $message+="`r`n`r`n本次會開 SI 做原流程對照，成品使用原流程 XML。" }
            else { $message+="`r`n`r`n本次優先免開 SI；檢查未通過會改用原流程，執行 17.2 時使用原流程。" }
        }
        if (!(Ask-Inline '確認本批次設定' $message '確認開始' '返回修改')) { return }
        $form.TopMost = $keepFront.Checked
        Note "執行版本 $script:runRelease；Editor：$script:editor"
        $script:exporter = Join-Path ([IO.Path]::GetDirectoryName($script:editor)) 'ipc2581_out.exe'
        if (!(Test-Path -LiteralPath $script:exporter)) { throw '該 Cadence bin 資料夾找不到 ipc2581_out.exe。' }
        Assert-Release $script:exporter $script:runRelease $true
        $script:importer = Join-Path ([IO.Path]::GetDirectoryName($script:editor)) 'ipc2581_in.exe'
        Assert-Release $script:importer $script:runRelease $true
        $script:importCapabilityChecked = $false
        $script:siDirectEnabled = [bool]$directSi.Checked
        $script:siCompareEnabled = [bool]($directSi.Checked -and $compareSi.Checked)
        $script:mappingHelpChecked = $false
        $script:mappingHelpError = $null
        $script:extractCapabilityChecked = $false
        $script:extractCapabilityError = $null
        if ($script:siDirectEnabled) {
            if ($script:siCompareEnabled) { Note 'v49.7：先免開檔讀 Film 並匯出，再開 SI 做銅層／鑽孔對照；成品使用原流程 XML。' }
            else { Note 'v49.7：新 SI 依本次原生 Film、銅層、工具及 XML 檢查放行，不要求既有存證；額外非銅層保留。' }
        } else { Note 'v49.7：未勾選免開 SI，使用原流程。' }
        Note '匯出固定 IPC2581-A／INCH，沿用 FULL 截圖對應的內容參數；實際 Film 可用性另行檢查。'
        $script:offset = 0
        $script:completedWork = New-Object 'Collections.Generic.List[object]'
        $script:index = 0
        $script:session = $null
        $script:cancelled = $false
        $script:ipcClearApproved = $null
        $stop.Enabled = $true
        $script:activeInputIdentity=$null
        $requests=@($grid.Rows | ForEach-Object { [pscustomobject]@{Source=[string]$_.Cells[0].Value;Tag=[string]$_.Cells[1].Value;Row=($_.Index+1)} })
        $reuseEnabled=$script:siDirectEnabled -and !$script:siCompareEnabled
        if ($reuseEnabled -and !$script:reuseRulesReady) { Test-BatchReuseRules; $script:reuseRulesReady=$true }
        $script:reusePlan=New-ReusePlan $requests $final.Text (Get-ReuseContext) $reuseEnabled
        $nativeCount=$script:reusePlan.Groups.Count
        if ($script:reusePlan.Aliases.Count) {
            Note ('同批次內容核對：{0} 份輸出、{1} 次實際疊圖；其餘 {2} 份待原工作正常結束後重用已驗證成品。' -f $requests.Count,$nativeCount,$script:reusePlan.Aliases.Count)
        }
        Note '整批共用一個專用 Allegro（含 17.4 執行 17.2）；全部實際疊圖完成後才關閉。'
        $watch = $null
        try {
            $watchInfo = New-Object Diagnostics.ProcessStartInfo
            $watchInfo.FileName = Join-Path $PSHOME 'powershell.exe'
            $watchInfo.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "' + (Join-Path $base 'ConsoleWatch.ps1') + '" -OwnerId ' + $PID
            $watchInfo.UseShellExecute = $false
            $watchInfo.CreateNoWindow = $true
            $watch = [Diagnostics.Process]::Start($watchInfo)
        } catch { Note '自動縮小命令列視窗未啟動，可手動縮小視窗。' }
        # BEGIN SHARED EDITOR BATCH (also exercised by Test_EditorLifecycle.ps1)
        if ($script:cancelled) { throw '已停止後續板檔。' }
        Start-BatchEditor $nativeCount
        $progress.Value = 0
        $progress.Maximum = 4 * $grid.Rows.Count
        $recoveryUsed = $false
        foreach ($group in $script:reusePlan.Groups) {
            $script:activeInputIdentity=$group.Identity
            $script:index++
            if ($script:cancelled) { throw '已停止後續板檔。' }
            try {
                Overlay $group.Request.Source $final.Text $group.Request.Tag
            } catch {
                if (!$script:cancelled -and !$recoveryUsed -and $script:index -gt 1 -and $script:session.HasExited -and
                    !(Test-Path -LiteralPath (JobPath 'source_open_started')) -and
                    !(Test-Path -LiteralPath (JobPath 'source.open')) -and
                    !(Test-Path -LiteralPath (JobPath 'target_open_started')) -and
                    !(Test-Path -LiteralPath (JobPath 'source_skipped'))) {
                    $recoveryUsed = $true
                    $previousBatch = $script:batch
                    Note ("Editor 在下一張 SI 開啟前結束，僅重新啟動一次並接續第 $script:index 張。原工作紀錄：$previousBatch")
                    $upgradeTimer.Stop()
                    if ($script:upgradeWindow) { $script:upgradeWindow.Restore($script:runRelease) }
                    $script:session.Dispose()
                    $script:session = $null
                    Start-BatchEditor $nativeCount $script:index
                    [IO.File]::WriteAllText((Join-Path $script:batch 'recovery_from.txt'),$previousBatch)
                    [IO.File]::WriteAllText((Join-Path $previousBatch 'recovery_to.txt'),$script:batch)
                    Overlay $group.Request.Source $final.Text $group.Request.Tag
                } else { throw }
            }
            $group.Output=$script:result
            $group.OutputHash=Get-ReuseHash $script:result
            $group.Job=$script:job;$group.Batch=$script:batch
            $script:offset += 4
        }
        if ($script:session) { Close-CompletedEditor }
        Publish-ReusedOutputs $script:reusePlan $final.Text
        # END SHARED EDITOR BATCH
    } catch {
        Write-EditorDiagnostic $_.Exception.Message
        Note ("停止：" + $_.Exception.Message)
    }
    finally {
        $form.TopMost = $false
        $upgradeTimer.Stop()
        if ($script:upgradeWindow) { $script:upgradeWindow.Restore($script:runRelease) }
        if ($script:session) {
            try { if (!$script:session.HasExited) { $script:session.Kill(); [void]$script:session.WaitForExit(5000) } }
            catch { Note ('請手動關閉本次專用 Editor：' + $_.Exception.Message) }
            $script:session.Dispose()
            $script:session = $null
        }
        if ($watch) {
            try { if (!$watch.HasExited) { $watch.Kill() } } catch {} finally { $watch.Dispose() }
        }
        $stop.Enabled = $false
        $script:busy = $false
        $script:activeInputIdentity=$null;$script:reusePlan=$null
        foreach ($c in @($add,$remove,$browse,$removeFinal,$grid,$final,$release,$pickExe,$directSi,$compareSi,$advanced)) { $c.Enabled = $true }
        $compareSi.Enabled=$directSi.Checked
        Refresh-State
    }
})
foreach ($control in $form.Controls) {
    if ($control.Top -ge 340) { $control.Top += 24 }
}
$finalVersion.SetBounds(16,114,690,24)
$recheck.SetBounds(718,114,106,26)
# Embedded confirmation replaces the log area only while a decision is pending.
$confirmPanel = New-Object Windows.Forms.Panel
$confirmPanel.Bounds = $info.Bounds
$confirmPanel.BorderStyle = 'FixedSingle'
$confirmPanel.BackColor = [Drawing.Color]::AliceBlue
$confirmPanel.Visible = $false
$confirmTitle = New-Object Windows.Forms.Label
$confirmTitle.SetBounds(12,8,778,26)
$confirmText = New-Object Windows.Forms.TextBox
$confirmText.SetBounds(12,36,778,117)
$confirmText.Multiline = $true
$confirmText.ReadOnly = $true
$confirmText.ScrollBars = 'Vertical'
$confirmText.BackColor = [Drawing.Color]::AliceBlue
$confirmText.BorderStyle = 'None'
$confirmYes = New-Object Windows.Forms.Button
$confirmYes.SetBounds(488,165,145,34)
$confirmNo = New-Object Windows.Forms.Button
$confirmNo.SetBounds(645,165,145,34)
$confirmPanel.Controls.AddRange([Windows.Forms.Control[]]@($confirmTitle,$confirmText,$confirmYes,$confirmNo))
$form.Controls.Add($confirmPanel)
$script:inlinePending = $false
$script:inlineAnswer = $null
$confirmYes.Add_Click({ if ($script:inlinePending) { $script:inlineAnswer = $true } })
$confirmNo.Add_Click({ if ($script:inlinePending) { $script:inlineAnswer = $false } })
$form.Add_FormClosing({param($sender,$event)
    if ($script:inlinePending) {
        $event.Cancel = $true
        $script:inlineAnswer = $false
    }
})
function Ask-Inline([string]$title,[string]$message,[string]$accept,[string]$decline) {
    if ($script:inlinePending) { return $false }
    $script:inlinePending = $true
    $script:inlineAnswer = $null
    $states = @()
    $oldTopMost = $form.TopMost
    try {
        foreach ($control in $form.Controls) {
            if ($control -ne $confirmPanel) {
                $states += [pscustomobject]@{ Control=$control; Enabled=$control.Enabled }
                $control.Enabled = $false
            }
        }
        $confirmTitle.Text = $title
        $confirmText.Text = $message
        $confirmText.SelectionStart = 0
        $confirmText.ScrollToCaret()
        $confirmYes.Text = $accept
        $confirmNo.Text = $decline
        $confirmNo.Visible = ![string]::IsNullOrEmpty($decline)
        $confirmPanel.Visible = $true
        $confirmPanel.BringToFront()
        if ($keepFront.Checked) { $form.TopMost = $true }
        # Focus the safe alternative. Enter is not bound to automatic acceptance.
        if ($confirmNo.Visible) { [void]$confirmNo.Focus() } else { [void]$confirmYes.Focus() }
        while ($null -eq $script:inlineAnswer -and !$form.IsDisposed) {
            [Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 30
        }
        return ($script:inlineAnswer -eq $true)
    } finally {
        $confirmPanel.Visible = $false
        foreach ($state in $states) {
            if (!$state.Control.IsDisposed) { $state.Control.Enabled = $state.Enabled }
        }
        $form.TopMost = $oldTopMost
        $script:inlinePending = $false
        Refresh-State
    }
}
. (Join-Path $base 'BatchImport.ps1')
. (Join-Path $base 'BatchReuse.ps1')
. (Join-Path $base 'BatchReuseTests.ps1')
. (Join-Path $base 'SiFastPath.ps1')
. (Join-Path $base 'FilmMapping.ps1')
. (Join-Path $base 'SiVerifiedPath.ps1')
. (Join-Path $base 'SiLayerComparison.ps1')
. (Join-Path $base 'SiParameters.ps1')
. (Join-Path $base 'SiParameterTests.ps1')
. (Join-Path $base 'BoardVersion.ps1')
. (Join-Path $base 'NonCopper.ps1')
Refresh-State
Show-Installation
[void]$form.ShowDialog()
