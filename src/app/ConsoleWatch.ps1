# Separate console-free worker. Operate only on classic console windows whose
# attached clients all belong to the current overlay tool.
param([int]$OwnerId)
$ErrorActionPreference = 'Stop'
$owner = [Diagnostics.Process]::GetProcessById($OwnerId)
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class OverlayConsole {
    [DllImport("kernel32.dll")] static extern bool AttachConsole(uint pid);
    [DllImport("kernel32.dll")] static extern bool FreeConsole();
    [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
    [DllImport("kernel32.dll")] static extern uint GetConsoleProcessList([Out] uint[] ids, uint count);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr window, StringBuilder name, int size);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr window, int command);

    public static bool TryMinimize(uint pid, uint[] allowed) {
        if (!AttachConsole(pid)) return false;
        try {
            IntPtr window = GetConsoleWindow();
            if (window == IntPtr.Zero || !IsWindowVisible(window)) return false;
            var name = new StringBuilder(64);
            GetClassName(window, name, name.Capacity);
            if (name.ToString() != "ConsoleWindowClass") return false;
            var clients = new uint[64];
            uint count = GetConsoleProcessList(clients, (uint)clients.Length);
            if (count == 0 || count > clients.Length) return false;
            var owned = new HashSet<uint>(allowed);
            for (int i = 0; i < count; i++)
                if (!owned.Contains(clients[i])) return false;
            return IsIconic(window) || ShowWindowAsync(window, 7); // SW_SHOWMINNOACTIVE
        } finally { FreeConsole(); }
    }
}
'@
$handled = @{}
while (!$owner.HasExited) {
    $snapshot = @(Get-CimInstance Win32_Process -Property @('ProcessId','ParentProcessId','CreationDate','Name'))
    $children = $snapshot | Group-Object -Property ParentProcessId -AsHashTable -AsString
    $root = $snapshot | Where-Object ProcessId -eq $OwnerId
    if (!$root -or $owner.HasExited) { break }
    $tree = @($root)
    $owned = @{$OwnerId = $true}
    for ($i = 0; $i -lt $tree.Count; $i++) {
        $parent = $tree[$i]
        foreach ($child in $children[[string]$parent.ProcessId]) {
            if ($child -and !$owned.ContainsKey([int]$child.ProcessId) -and $child.CreationDate -ge $parent.CreationDate) {
                $owned[[int]$child.ProcessId] = $true
                $tree += $child
            }
        }
    }
    foreach ($child in $tree) {
        if ($child.Name -notin @('cmd.exe','ipc2581_in.exe','ipc2581_out.exe','allegro.exe')) { continue }
        $key = '{0}/{1}' -f $child.ProcessId,$child.CreationDate.Ticks
        if (!$handled.ContainsKey($key) -and [OverlayConsole]::TryMinimize($child.ProcessId,[uint32[]]$owned.Keys)) {
            $handled[$key] = $true
        }
    }
    Start-Sleep -Milliseconds 750
}
