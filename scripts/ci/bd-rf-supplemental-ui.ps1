# Isolated runner UI proof; UIA/desktop capability is environment-dependent.
param([Parameter(Mandatory=$true)][string]$Target,[Parameter(Mandatory=$true)][string]$Fixture,[Parameter(Mandatory=$true)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
$proof = [ordered]@{ provider_available=$false; argus_bright_fraction=$null; argus_black_fraction=$null; argus_light_surface=$false; argus_child_bounds=$null; argus_tab_count_initial=$null; argus_tab_count_plus=$null; task_manager_clicked=$false; argus_native_child=$false; argus_one_pid=$false; new_tab_explorer=$false; plus_reused_argus_pid=$false; date_header_visible=$false; drive_menu_visible=$false; drive_menu_new_folder=$false; selected_item_new_folder=$false; selected_item_created_folder=$false; source_mode_clicked=$false; source_auto_result=$false; preview_observed=$false; limitations=@() }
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
   [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
   public static uint WindowPid(IntPtr h) { uint p; GetWindowThreadProcessId(h,out p);return p; }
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
        if ([BdUi]::WindowPid([BdUi]::GetForegroundWindow()) -ne [uint32]$app.Id) {
            $null=[BdUi]::SetForegroundWindow($hwnd)
            Start-Sleep -Milliseconds 180
            if ([BdUi]::WindowPid([BdUi]::GetForegroundWindow()) -ne [uint32]$app.Id) { return $false }
        }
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
        if ([BdUi]::WindowPid([BdUi]::GetForegroundWindow()) -ne [uint32]$app.Id) { return $false }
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
    function Tabs { @(Elements | Where-Object {$_.Current.ControlType.ProgrammaticName -eq 'ControlType.TabItem' -and !$_.Current.IsOffscreen}) }
    function Guest-Pixels([uint32]$guestPid) {
        $best = $null; $size=0
        foreach($h in [BdUi]::VisibleChildren($hwnd,$guestPid)) {
            $r=New-Object BdUi+Rect
            if([BdUi]::GetWindowRect($h,[ref]$r)) {
                $area=($r.Right-$r.Left)*($r.Bottom-$r.Top)
                if($area -gt $size) {$best=$r;$size=$area}
            }
        }
        if (!$best -or $size -lt 10000) { return }
        $w=$best.Right-$best.Left;$h=$best.Bottom-$best.Top
        $desk=[System.Windows.Forms.SystemInformation]::VirtualScreen
        if($best.Left -lt $desk.Left -or $best.Top -lt $desk.Top -or $best.Right -gt $desk.Right -or $best.Bottom -gt $desk.Bottom) { return }
        $bmp=New-Object Drawing.Bitmap($w,$h)
        try {
            $g=[Drawing.Graphics]::FromImage($bmp)
            try {$g.CopyFromScreen($best.Left,$best.Top,0,0,$bmp.Size)} finally {$g.Dispose()}
            $bmp.Save((Join-Path $OutputDirectory 'argus-guest-native-area.png'),[Drawing.Imaging.ImageFormat]::Png)
            $n=0;$bright=0;$black=0
            for($y=0;$y -lt $h;$y+=8) {
                for($x=0;$x -lt $w;$x+=8) {
                    $c=$bmp.GetPixel($x,$y);$lum=0.2126*$c.R+0.7152*$c.G+0.0722*$c.B
                    $n++
                    if($lum -ge 180) {$bright++}
                    if($lum -le 15) {$black++}
                }
            }
            $proof.argus_child_bounds=@($best.Left,$best.Top,$w,$h)
            $proof.argus_bright_fraction=[math]::Round($bright/$n,4)
            $proof.argus_black_fraction=[math]::Round($black/$n,4)
            $proof.argus_light_surface=$proof.argus_bright_fraction -gt 0.5
        } finally {$bmp.Dispose()}
    }
    # The first screenshot already proves Windows date/time and sidebar placement.
    $proof.argus_tab_count_initial=@(Tabs).Count
    $task=Find-El '^Task Manager$' 'ControlType.ListItem'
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
        Start-Sleep -Seconds 2
        $null=Read-Tree 'task-manager'; Capture 'task-manager'
        if($proof.argus_native_child) { Guest-Pixels ([uint32]$guests[0].Id) }
        $oldGuest=@($guests | ForEach-Object Id)
        $tabs0=@(Tabs).Count
        if(Click-El (Find-El '^New tab$' 'ControlType.Button')) {
            $rows=@(Read-Tree 'new-explorer-tab'); Capture 'new-explorer-tab'
            $proof.argus_tab_count_plus=@(Tabs).Count
            $proof.new_tab_explorer=$proof.argus_tab_count_plus -eq ($tabs0+1) -and [bool](Find-El '^Search file names$')
            if ($oldGuest.Count -eq 1 -and (Click-El (Find-El '^Task Manager$' 'ControlType.ListItem'))) {
                Start-Sleep -Milliseconds 900
                $guest2=@(Argus-Processes)
                $proof.plus_reused_argus_pid=$guest2.Count -eq 1 -and $guest2[0].Id -eq $oldGuest[0] -and [BdUi]::VisibleChildren($hwnd,[uint32]$guest2[0].Id).Count -gt 0
                Capture 'task-manager-return'
                $null=Read-Tree 'task-manager-return'
            }
        }
    }
    # Return to the fixed fixture tab, then search without Enter.
    $fixtureTab=Find-El '^bd-explorer-ci-fixture$' 'ControlType.TabItem'
    if(Click-El $fixtureTab) {
        $decoyInitially=[bool](Find-El '^beta-decoy\.txt$')
        $toggle=Find-El '^File names.*switch to file contents$' 'ControlType.Button'
        if($toggle -and (Click-El $toggle)) {
            $proof.source_mode_clicked=$true
            $edit=Find-El '^Search file contents$' 'ControlType.Edit'
            if(Click-El $edit) {
                $null=Send-Keys 'BDRF_SOURCE_PROBE_12345'
                for($i=0;$i -lt 20;$i++) {
                    if((Find-El '^alpha-source\.asp$') -and !(Find-El '^beta-decoy\.txt$')) {break}
                    Start-Sleep -Milliseconds 500
                }
                $row=Find-El '^alpha-source\.asp$'
                $proof.source_auto_result=$decoyInitially -and [bool]$row -and !(Find-El '^beta-decoy\.txt$')
                $null=Read-Tree 'source-auto-search'; Capture 'source-auto-search'
                if($row -and (Move-On $row)) {
                    Start-Sleep -Seconds 2
                    $rows=@(Read-Tree 'source-hover-preview'); Capture 'source-hover-preview'
                    $proof.preview_observed=@($rows | Where-Object {$_.name -match 'context line [0-9]+'}).Count -gt 0
                }
                $null=Send-Keys '{ESC}'
                Start-Sleep -Milliseconds 500
            }
        }
    }
    # Context menu checks LAST, because its popup can be a separate native window.
    if((Click-El (Find-El '^alpha-source\.asp$')) -and (Click-El (Find-El '^alpha-source\.asp$') $true)) {
        $null=Read-Tree 'selected-file-menu'; Capture 'selected-file-menu'
        $front=[BdUi]::GetForegroundWindow()
        $menuRoot=if([BdUi]::WindowPid($front) -eq [uint32]$app.Id -and $front -ne $hwnd){[System.Windows.Automation.AutomationElement]::FromHandle($front)}else{$null}
        if($menuRoot) {
            $rows=@($menuRoot.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object {try{[pscustomobject]@{name=$_.Current.Name;type=$_.Current.ControlType.ProgrammaticName;offscreen=$_.Current.IsOffscreen}}catch{}})
            ConvertTo-Json -InputObject $rows -Depth 5 | Set-Content (Join-Path $OutputDirectory 'selected-file-popup-uia.json') -Encoding UTF8
            $proof.selected_item_new_folder=@($rows | Where-Object name -match '^New folder$').Count -gt 0
        }
        $null=Send-Keys '{ESC}'
        $null=[BdUi]::SetForegroundWindow($hwnd)
        Start-Sleep -Milliseconds 450
    }
    $drive=Find-El '^Temp \(D:\)$|^Windows \(C:\)$' 'ControlType.ListItem'
    if($drive -and (Click-El $drive $true)) {
        $null=Read-Tree 'drive-menu'; Capture 'drive-menu'
        $proof.drive_menu_visible=$true
        $front=[BdUi]::GetForegroundWindow()
        $menuRoot=if([BdUi]::WindowPid($front) -eq [uint32]$app.Id -and $front -ne $hwnd){[System.Windows.Automation.AutomationElement]::FromHandle($front)}else{$null}
        if($menuRoot) {
            $rows=@($menuRoot.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object {try{[pscustomobject]@{name=$_.Current.Name;type=$_.Current.ControlType.ProgrammaticName;offscreen=$_.Current.IsOffscreen}}catch{}})
            ConvertTo-Json -InputObject $rows -Depth 5 | Set-Content (Join-Path $OutputDirectory 'drive-popup-uia.json') -Encoding UTF8
        }
        $null=Send-Keys '{ESC}'
    }
} catch {
    $proof.limitations += $_.Exception.Message
} finally {
    $proof | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $OutputDirectory 'ui-proof.json') -Encoding UTF8
    Write-Host ($proof | ConvertTo-Json -Depth 8 -Compress)
}
