# Isolated runner UI proof; UIA/desktop capability is environment-dependent.
param([Parameter(Mandatory=$true)][string]$Target,[Parameter(Mandatory=$true)][string]$Fixture,[Parameter(Mandatory=$true)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
$proof = [ordered]@{ provider_available=$false; task_manager_clicked=$false; argus_native_child=$false; argus_one_pid=$false; new_tab_explorer=$false; plus_reused_argus_pid=$false; date_header_visible=$false; drive_menu_visible=$false; drive_menu_new_folder=$false; selected_item_new_folder=$false; selected_item_created_folder=$false; source_mode_clicked=$false; source_auto_result=$false; preview_observed=$false; limitations=@() }
try {
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Windows.Forms,System.Drawing
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class BdUi {
   [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
   [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
   [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
   [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
   [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
   [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
   [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
   [DllImport("user32.dll")] public static extern void mouse_event(uint flags,uint dx,uint dy,uint data,UIntPtr extra);
   [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
   delegate bool EnumFn(IntPtr h, IntPtr l);
   [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h,EnumFn f,IntPtr p);
   public static IntPtr[] VisibleChildren(IntPtr h,uint pid) {
     var all=new List<IntPtr>();
     EnumChildWindows(h, (n,p) => { uint i; GetWindowThreadProcessId(n, out i); if (i==pid && IsWindowVisible(n)) all.Add(n); return true; }, IntPtr.Zero);
     return all.ToArray();
   }
}
'@
    $app = @(Get-Process -Name bd-explorer-rf | Where-Object { $_.Path -eq (Join-Path $Target 'current\bd-explorer-rf.exe') -and $_.MainWindowHandle -ne 0 } | Select-Object -First 1)
    if (!$app.Count) { throw 'No installed app window for UIA.' }
    $app = $app[0]
    $hwnd = $app.MainWindowHandle
    $null=[BdUi]::ShowWindow($hwnd,9)
    $null=[BdUi]::SetForegroundWindow($hwnd)
    Start-Sleep -Milliseconds 600
    if ([BdUi]::GetForegroundWindow() -ne $hwnd) { throw 'Runner cannot place the app in the foreground; no keyboard or mouse input sent.' }
    $root=[System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
    function Elements {
        $root.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)
    }
    function Read-Tree([string]$Stage) {
        $list=@(Elements | ForEach-Object {
            try { [pscustomobject]@{ name=$_.Current.Name; type=$_.Current.ControlType.ProgrammaticName; id=$_.Current.AutomationId; offscreen=$_.Current.IsOffscreen; bbox=$_.Current.BoundingRectangle.ToString() } } catch {}
        })
        ConvertTo-Json -InputObject $list -Depth 5 | Set-Content (Join-Path $OutputDirectory "$Stage-uia.json") -Encoding UTF8
        $list
    }
    function Find-El([string]$Name,[string]$Type = '') {
        foreach ($e in (Elements)) {
            try {
                if (!$e.Current.IsOffscreen -and $e.Current.Name -match $Name -and (!$Type -or $e.Current.ControlType.ProgrammaticName -eq $Type)) { return $e }
            } catch {}
        }
        return $null
    }
    function Move-On($e) {
        if (!$e) { return $false }
        if ([BdUi]::GetForegroundWindow() -ne $hwnd) { return $false }
        $rect=New-Object BdUi+Rect
        if (![BdUi]::GetWindowRect($hwnd,[ref]$rect)) { return $false }
        $b=$e.Current.BoundingRectangle
        if ($b.IsEmpty -or $b.Width -le 0 -or $b.Height -le 0) { return $false }
        $x=[int]($b.X+$b.Width/2); $y=[int]($b.Y+$b.Height/2)
        if ($x -lt $rect.Left -or $x -ge $rect.Right -or $y -lt $rect.Top -or $y -ge $rect.Bottom) { return $false }
        return [BdUi]::SetCursorPos($x,$y)
    }
    function Click-El($e,[bool]$Right = $false) {
        if (!(Move-On $e)) { return $false }
        Start-Sleep -Milliseconds 120
        if ($Right) { [BdUi]::mouse_event(8,0,0,0,[UIntPtr]::Zero); [BdUi]::mouse_event(16,0,0,0,[UIntPtr]::Zero) }
        else { [BdUi]::mouse_event(2,0,0,0,[UIntPtr]::Zero); [BdUi]::mouse_event(4,0,0,0,[UIntPtr]::Zero) }
        Start-Sleep -Milliseconds 500
        return $true
    }
    function Send-Keys([string]$Keys) {
        if ([BdUi]::GetForegroundWindow() -ne $hwnd) { return $false }
        [System.Windows.Forms.SendKeys]::SendWait($Keys)
        return $true
    }
    function Capture([string]$Name) {
        try {
            $r=New-Object BdUi+Rect
            if (![BdUi]::GetWindowRect($hwnd,[ref]$r)) { return }
            $desk=[System.Windows.Forms.SystemInformation]::VirtualScreen
            $l=[Math]::Max($r.Left,$desk.Left); $t=[Math]::Max($r.Top,$desk.Top)
            $w=[Math]::Min($r.Right,$desk.Right)-$l; $h=[Math]::Min($r.Bottom,$desk.Bottom)-$t
            if ($w -le 0 -or $h -le 0) { return }
            $bitmap=New-Object Drawing.Bitmap($w,$h)
            try {
                $graphics=[Drawing.Graphics]::FromImage($bitmap)
                try { $graphics.CopyFromScreen($l,$t,0,0,$bitmap.Size) } finally { $graphics.Dispose() }
                $bitmap.Save((Join-Path $OutputDirectory "$Name.png"),[Drawing.Imaging.ImageFormat]::Png)
            } finally { $bitmap.Dispose() }
        } catch { $proof.limitations += "Screenshot $Name unavailable: $($_.Exception.Message)" }
    }
    function Argus-Processes {
        @(Get-Process -Name Argus -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path -match '\\bd-explorer-argus-[0-9a-f]+\\Argus.exe$' })
    }
    $arrival=@(Read-Tree 'initial-folder')
    Capture 'initial-folder'
    if ($arrival.Count -eq 0) { throw 'No accessible app descendants from UIAutomation provider.' }
    $proof.provider_available=$true
    $proof.date_header_visible=[bool](Find-El '^(Date modified|Modified)$')
    # Read the actual selected-file context menu.
    $item=Find-El '(^|.*\b)alpha-source\.asp($|\b)'
    if ($item -and (Click-El $item)) {
        if (Click-El (Find-El '(^|.*\b)alpha-source\.asp($|\b)') $true) {
            $null=Read-Tree 'selected-file-menu'; Capture 'selected-file-menu'
            $newFolder=Find-El '^New folder(?:\s*\(Ctrl\+Shift\+N\))?$'
            $proof.selected_item_new_folder=[bool]$newFolder
            if($newFolder) {
                $dirsBefore=@(Get-ChildItem -LiteralPath $Fixture -Directory | ForEach-Object Name)
                if(Click-El $newFolder) {
                    Start-Sleep -Milliseconds 600
                    $dirsAfter=@(Get-ChildItem -LiteralPath $Fixture -Directory | ForEach-Object Name)
                    $proof.selected_item_created_folder=@($dirsAfter | Where-Object {$_ -notin $dirsBefore}).Count -eq 1
                    $null=Send-Keys '{ESC}'
                    Capture 'selected-file-create-folder'
                }
            } else { $null=Send-Keys '{ESC}' }
        }
    }
    # Native drive context menu: only if an actual drive row is exposed.
    $drive=Find-El '\([A-Z]:\)$|^[A-Z]:\\?$' 'ControlType.ListItem'
    if ($drive -and (Click-El $drive $true)) {
        $rows=@(Read-Tree 'drive-menu'); Capture 'drive-menu'
        $proof.drive_menu_visible=$rows.Count -gt 0
        $proof.drive_menu_new_folder=[bool](Find-El '^New folder(?:\b|$)')
        $null=Send-Keys '{ESC}'
    }
    # A Task Manager sidebar click must launch exactly one guest process and attach its real native child.
    $task=Find-El '^Task Manager$' 'ControlType.ListItem'
    if (!$task) { $task=Find-El '^Task Manager$' }
    if (Click-El $task) {
        $proof.task_manager_clicked=$true
        $guests=@()
        for($i=0;$i -lt 40;$i++) {
            $guests=@(Argus-Processes)
            if($guests.Count -eq 1 -and [BdUi]::VisibleChildren($hwnd,[uint32]$guests[0].Id).Count -gt 0) { break }
            Start-Sleep -Milliseconds 500
        }
        $proof.argus_one_pid=$guests.Count -eq 1
        $proof.argus_native_child=$guests.Count -eq 1 -and [BdUi]::VisibleChildren($hwnd,[uint32]$guests[0].Id).Count -gt 0
        $proof.argus_pid=@($guests | ForEach-Object Id)
        $null=Read-Tree 'task-manager'; Capture 'task-manager'
        $plus=Find-El '^New tab$' 'ControlType.Button'
        if ($plus -and (Click-El $plus)) {
            $rows=@(Read-Tree 'new-explorer-tab'); Capture 'new-explorer-tab'
            $proof.new_tab_explorer= [bool](Find-El '^Search file names$') -and $rows.Count -gt 0
            $oldGuest=@($guests | ForEach-Object Id)
            if ($oldGuest.Count -eq 1 -and (Click-El (Find-El '^Task Manager$' 'ControlType.ListItem'))) {
                Start-Sleep -Milliseconds 900
                $guest2=@(Argus-Processes)
                $proof.plus_reused_argus_pid=$guest2.Count -eq 1 -and $guest2[0].Id -eq $oldGuest[0]
                Capture 'task-manager-return'
            }
        }
    }
    # Return to the controlled file fixture by its favorite row or ordinary location input.
    $pin=Find-El '^favorite-keep$'
    if ($pin -and (Click-El $pin)) { $null=Send-Keys '%{UP}'; Start-Sleep -Milliseconds 600 }
    else {
        if (Send-Keys '^l') {
            $null=Send-Keys $Fixture.Replace('{','{{}').Replace('}','{}}')
            $null=Send-Keys '{ENTER}'
            Start-Sleep -Milliseconds 600
        }
    }
    $toggle=Find-El 'File names.*switch to file contents|switch to file contents' 
    if ($toggle -and (Click-El $toggle)) {
        $proof.source_mode_clicked=$true
        if (Send-Keys '^f') {
            $decoyInitially=[bool](Find-El '(^|.*\b)beta-decoy\.txt($|\b)')
            $null=Send-Keys 'BDRF_SOURCE_PROBE_12345'
            # Do NOT press Enter: verify committed text starts the search itself.
            for ($j=0;$j -lt 20;$j++) {
                if ((Find-El '(^|.*\b)alpha-source\.asp($|\b)') -and !(Find-El '(^|.*\b)beta-decoy\.txt($|\b)')) { break }
                Start-Sleep -Milliseconds 500
            }
            $row=Find-El '(^|.*\b)alpha-source\.asp($|\b)'
            $proof.source_auto_result=$decoyInitially -and [bool]$row -and !(Find-El '(^|.*\b)beta-decoy\.txt($|\b)')
            $null=Read-Tree 'source-auto-search'; Capture 'source-auto-search'
            if ($row -and (Move-On $row)) {
                Start-Sleep -Seconds 2
                $rows=@(Read-Tree 'source-hover-preview'); Capture 'source-hover-preview'
                $proof.preview_observed=@($rows | Where-Object { $_.name -match 'context line [0-9]+' }).Count -gt 0
            }
        }
    }
} catch {
    $proof.limitations += $_.Exception.Message
} finally {
    $proof | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $OutputDirectory 'ui-proof.json') -Encoding UTF8
    Write-Host ($proof | ConvertTo-Json -Depth 8 -Compress)
}
