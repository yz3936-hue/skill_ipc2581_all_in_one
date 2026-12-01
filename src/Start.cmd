@echo off
setlocal
set "IPC_OVERLAY_ENTRY=%~dp0app\Overlay.ps1"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; $ui={try { & $env:IPC_OVERLAY_ENTRY } catch { Add-Type -AssemblyName System.Windows.Forms; [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'IPC-2581 Overlay') }}; $p=New-Object Diagnostics.ProcessStartInfo; $p.FileName=Join-Path $PSHOME 'powershell.exe'; $p.Arguments='-NoProfile -STA -ExecutionPolicy RemoteSigned -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($ui.ToString())); $p.UseShellExecute=$false; $p.CreateNoWindow=$true; $p.WorkingDirectory=[IO.Path]::GetDirectoryName($env:IPC_OVERLAY_ENTRY); [void][Diagnostics.Process]::Start($p)"
if errorlevel 1 pause
exit /b
