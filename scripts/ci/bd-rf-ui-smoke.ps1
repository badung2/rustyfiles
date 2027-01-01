# Verify installed BD Explorer owned-popup lifecycle on a disposable Windows runner.
param([Parameter(Mandatory=$true)][string]$Target,[Parameter(Mandatory=$true)][string]$Fixture,[Parameter(Mandatory=$true)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing,UIAutomationClient,UIAutomationTypes
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class NativeProof {
 [StructLayout(LayoutKind.Sequential)] public struct Rect {public int Left,Top,Right,Bottom;}
 delegate bool EnumFn(IntPtr h,IntPtr l);
 [DllImport("user32.dll")] static extern bool EnumWindows(EnumFn fn,IntPtr p);
 [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h,EnumFn fn,IntPtr p);
 [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h,uint cmd);
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int cmd);
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,out Rect r);
 [DllImport("user32.dll")] public static extern IntPtr SetParent(IntPtr h,IntPtr p);
 [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr h);
 [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h,uint mode);
 [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int cx,int cy,uint flags);
 [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr h,int cmd);
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern IntPtr GetWindowLongPtr(IntPtr h,int index);
 [DllImport("user32.dll")] public static extern bool GetLayeredWindowAttributes(IntPtr h,out uint key,out byte alpha,out uint flags);
 [DllImport("user32.dll")] static extern int GetClassName(IntPtr h,StringBuilder b,int size);
 [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
 [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
 [DllImport("user32.dll")] public static extern void mouse_event(uint flags,uint dx,uint dy,uint data,UIntPtr ex);
 [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h,int attr,out int value,int size);
 public static uint Pid(IntPtr h){uint p;GetWindowThreadProcessId(h,out p);return p;}
 public static IntPtr[] Windows(uint pid,IntPtr parent) {
   var found=new List<IntPtr>();EnumFn cb=(h,l)=>{if(Pid(h)==pid && IsWindowVisible(h))found.Add(h);return true;};
   if(parent==IntPtr.Zero)EnumWindows(cb,IntPtr.Zero);else EnumChildWindows(parent,cb,IntPtr.Zero);
   return found.ToArray();
 }
 public static string Class(IntPtr h){var b=new StringBuilder(256);GetClassName(h,b,256);return b.ToString();}
 public static int Dwm(IntPtr h,int attr){int n;return DwmGetWindowAttribute(h,attr,out n,4)==0?n:-1;}
}
'@
$null=[NativeProof]::SetThreadDpiAwarenessContext([IntPtr](-4))
$proof=[ordered]@{task_sidebar_only=$false; sidebar_below_recycle=$false; one_guest=$false; popup_owned_correctly=$false; legible_light=$false; argus_search_focus=$false; explorer_plus_no_task_tab=$false; parked_after_plus=$false; same_guest_after_return=$false; menu_overlay_unoccluded=$false; settings_unoccluded=$false; move_resize_tracks_owner=$false; minimize_hides_popup=$false; restore_same_guest=$false; ordinary_window_covers_popup=$false; close_main_stops_guest=$false; no_github_star_notice=$false; dark_tested=$false; limitations=@()}
function Largest-Window([uint32]$ProcessId,[IntPtr]$Parent=[IntPtr]::Zero) {
    $best=[IntPtr]::Zero;$area=0
    foreach($h in [NativeProof]::Windows($ProcessId,$Parent)) {
        $r=New-Object NativeProof+Rect
        if([NativeProof]::GetWindowRect($h,[ref]$r)) {
            $a=($r.Right-$r.Left)*($r.Bottom-$r.Top)
            if($a -gt $area){$best=$h;$area=$a}
        }
    }
    return $best
}
function Window-Chain([IntPtr]$Hwnd) {
    $arr=@()
    for($i=0;$i -lt 5 -and $Hwnd -ne [IntPtr]::Zero;$i++) {
        $style=[NativeProof]::GetWindowLongPtr($Hwnd,-16).ToInt64()
        $ex=[NativeProof]::GetWindowLongPtr($Hwnd,-20).ToInt64()
        $key=[uint32]0;$alpha=[byte]0;$flags=[uint32]0
        $layered=[NativeProof]::GetLayeredWindowAttributes($Hwnd,[ref]$key,[ref]$alpha,[ref]$flags)
        $arr += [ordered]@{h='0x{0:x}' -f $Hwnd.ToInt64(); pid=[NativeProof]::Pid($Hwnd); class=[NativeProof]::Class($Hwnd); style='0x{0:x}' -f $style; exstyle='0x{0:x}' -f $ex; layered_bit=($ex -band 0x80000) -ne 0; noredirectionbitmap=($ex -band 0x200000) -ne 0; layered_attrs_ok=$layered; alpha=$alpha; layered_flags=$flags; dwm_backdrop=[NativeProof]::Dwm($Hwnd,38); dwm_cloaked=[NativeProof]::Dwm($Hwnd,14)}
        $Hwnd=[NativeProof]::GetParent($Hwnd)
    }
    return $arr
}
function Capture-Pixels([IntPtr]$Hwnd,[string]$Name) {
    $r=New-Object NativeProof+Rect
    if(![NativeProof]::GetWindowRect($Hwnd,[ref]$r)){throw "Missing rect $Name"}
    $desk=[System.Windows.Forms.SystemInformation]::VirtualScreen
    $x=[math]::Max($desk.Left,$r.Left);$y=[math]::Max($desk.Top,$r.Top);
    $w=[math]::Min($desk.Right,$r.Right)-$x;$h=[math]::Min($desk.Bottom,$r.Bottom)-$y
    if($w -lt 50 -or $h -lt 50){throw "Capture outside screen: $Name"}
    $bmp=New-Object Drawing.Bitmap($w,$h)
    try{
        $g=[Drawing.Graphics]::FromImage($bmp);try{$g.CopyFromScreen($x,$y,0,0,$bmp.Size)}finally{$g.Dispose()}
        $bmp.Save((Join-Path $OutputDirectory "$Name.png"),[Drawing.Imaging.ImageFormat]::Png)
        $hist=New-Object int[] 256;$sum=0.0;$n=0
        for($iy=0;$iy -lt $h;$iy+=2){for($ix=0;$ix -lt $w;$ix+=2){$c=$bmp.GetPixel($ix,$iy);$lum=[int][Math]::Round(0.2126*$c.R+0.7152*$c.G+0.0722*$c.B);$hist[$lum]++;$sum+=$lum;$n++}}
        function Quantile([double]$percent){$acc=0;for($j=0;$j -lt 256;$j++){$acc+=$hist[$j];if($acc -ge $n*$percent){return $j}};return 255}
        return [ordered]@{bounds=@($x,$y,$w,$h);min=Quantile(0.00001);p01=Quantile(0.01);p05=Quantile(0.05);p50=Quantile(0.5);dark_under_130=[math]::Round((($hist[0..130]|Measure-Object -Sum).Sum)/$n,4);mean=[math]::Round($sum/$n,2);chain=@(Window-Chain $Hwnd)}
    }finally{$bmp.Dispose()}
}
function Wait-Window([uint32]$ProcessId,[IntPtr]$Parent=[IntPtr]::Zero){
    for($i=0;$i -lt 60;$i++){[System.Windows.Forms.Application]::DoEvents();$h=Largest-Window $ProcessId $Parent;if($h -ne [IntPtr]::Zero){return $h};Start-Sleep -Milliseconds 300}
    throw "Window unavailable for PID $ProcessId"
}
function Get-BDApps { @(Get-Process -Name bd-explorer-rf -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq (Join-Path $Target 'current\bd-explorer-rf.exe')}) }
function Argus-Guests { @(Get-Process -Name Argus -ErrorAction SilentlyContinue | Where-Object {$_.Path -match '\\bd-explorer-argus-[0-9a-f]+\\Argus.exe$'}) }
function Elements([IntPtr]$Owner) {
    $a=[System.Windows.Automation.AutomationElement]::FromHandle($Owner)
    return $a.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)
}
function Find-El([IntPtr]$Owner,[string]$Name,[string]$Type='') {
    try {
      foreach($e in (Elements $Owner)) {
        try {if(!$e.Current.IsOffscreen -and $e.Current.Name -match $Name -and (!$Type -or $e.Current.ControlType.ProgrammaticName -eq $Type)){return $e}}catch{}
      }
    } catch {}
    return $null
}
function Tab-Rows([IntPtr]$Owner) {
    @(Elements $Owner | Where-Object {$_.Current.ControlType.ProgrammaticName -eq 'ControlType.TabItem' -and !$_.Current.IsOffscreen} | ForEach-Object {$_.Current.Name})
}
function Capture-Owner([IntPtr]$Owner,[string]$Name) {
    $null=Capture-Pixels $Owner $Name
    $list=@(Elements $Owner | ForEach-Object {try{[pscustomobject]@{name=$_.Current.Name;type=$_.Current.ControlType.ProgrammaticName;bbox=$_.Current.BoundingRectangle.ToString();offscreen=$_.Current.IsOffscreen}}catch{}})
    ConvertTo-Json -InputObject $list -Depth 4 | Set-Content (Join-Path $OutputDirectory "$Name-uia.json") -Encoding UTF8
}
function Focus-Owner([IntPtr]$Owner) {
    $null=[NativeProof]::SetForegroundWindow($Owner)
    Start-Sleep -Milliseconds 150
    return [NativeProof]::Pid([NativeProof]::GetForegroundWindow()) -eq [NativeProof]::Pid($Owner)
}
function Click-Element([IntPtr]$Owner,$e,[bool]$Right=$false) {
    if(!$e -or !(Focus-Owner $Owner)){return $false}
    $r=New-Object NativeProof+Rect
    if(![NativeProof]::GetWindowRect($Owner,[ref]$r)){return $false}
    $b=$e.Current.BoundingRectangle
    if($b.IsEmpty -or $b.Width -le 0 -or $b.Height -le 0){return $false}
    $x=[int]($b.X+$b.Width/2);$y=[int]($b.Y+$b.Height/2)
    if($x -lt $r.Left -or $x -ge $r.Right -or $y -lt $r.Top -or $y -ge $r.Bottom){return $false}
    if(![NativeProof]::SetCursorPos($x,$y)){return $false}
    if($Right){[NativeProof]::mouse_event(8,0,0,0,[UIntPtr]::Zero);[NativeProof]::mouse_event(16,0,0,0,[UIntPtr]::Zero)}
    else{[NativeProof]::mouse_event(2,0,0,0,[UIntPtr]::Zero);[NativeProof]::mouse_event(4,0,0,0,[UIntPtr]::Zero)}
    Start-Sleep -Milliseconds 350
    return $true
}
function Wait-Guest([IntPtr]$Owner) {
    $ownerPid=[NativeProof]::Pid($Owner)
    for($i=0;$i -lt 60;$i++){
        $g=@(Argus-Guests)
        if($g.Count -eq 1){
            foreach($panel in [NativeProof]::Windows($ownerPid,[IntPtr]::Zero)){
                $guest=Largest-Window $g[0].Id $panel
                if($guest -ne [IntPtr]::Zero -and [NativeProof]::GetParent($guest) -eq $panel -and [NativeProof]::GetWindow($panel,4) -eq $Owner){
                    return [pscustomobject]@{pid=$g[0].Id;panel=$panel;child=$guest}
                }
            }
        }
        Start-Sleep -Milliseconds 250
    }
    return $null
}
function Parked($g) {
    if(!$g){return $false}
    return [NativeProof]::IsWindow($g.panel) -and ![NativeProof]::IsWindowVisible($g.panel) -and [NativeProof]::GetWindow($g.panel,4) -eq [IntPtr]::Zero -and @(Argus-Guests | Where-Object Id -eq $g.pid).Count -eq 1
}
function Same-Guest($before,$after) {
    return $before -and $after -and $before.pid -eq $after.pid -and $before.child -eq $after.child -and $before.panel -eq $after.panel
}
function Send-OwnerKeys([IntPtr]$Owner,[string]$Keys) {
    if([NativeProof]::Pid([NativeProof]::GetForegroundWindow()) -ne [NativeProof]::Pid($Owner)){return $false}
    [System.Windows.Forms.SendKeys]::SendWait($Keys);return $true
}
$cover=$null
try{
    $m=@(Get-BDApps | Where-Object MainWindowHandle -ne ([IntPtr]::Zero) | Select-Object -First 1)
    if(!$m.Count){throw 'No main installed app window'}
    $main=$m[0];$hwnd=$main.MainWindowHandle
    if(!(Focus-Owner $hwnd)){throw 'Cannot focus installed app window; no UI mouse sent'}
    $beforeTabs=@(Tab-Rows $hwnd)
    $task=Find-El $hwnd '^Task Manager$' 'ControlType.ListItem'
    $recycle=Find-El $hwnd '^Recycle Bin$' 'ControlType.ListItem'
    if($task -and $recycle){$proof.sidebar_below_recycle=$task.Current.BoundingRectangle.Y -gt $recycle.Current.BoundingRectangle.Y}
    Capture-Owner $hwnd 'initial-explorer'
    if(!(Click-Element $hwnd $task)){throw 'Could not click Task Manager sidebar'}
    $guest=Wait-Guest $hwnd
    if(!$guest){throw 'No actual owned-popup Argus after sidebar click'}
    $proof.one_guest=@(Argus-Guests).Count -eq 1
    $tabsAfter=@(Tab-Rows $hwnd)
    $proof.task_sidebar_only=$tabsAfter.Count -eq $beforeTabs.Count -and @($tabsAfter | Where-Object { $_ -eq 'Task Manager' }).Count -eq 0 -and !(Compare-Object $beforeTabs $tabsAfter)
    $ps=[NativeProof]::GetWindowLongPtr($guest.panel,-16).ToInt64()
    $px=[NativeProof]::GetWindowLongPtr($guest.panel,-20).ToInt64()
    $ox=[NativeProof]::GetWindowLongPtr($hwnd,-20).ToInt64()
    $cs=[NativeProof]::GetWindowLongPtr($guest.child,-16).ToInt64()
    $proof.popup_owned_correctly=($ps -band 0x80000000) -ne 0 -and ($px -band 0x80) -ne 0 -and ($px -band 8) -eq ($ox -band 8) -and ($cs -band 0x40000000) -ne 0 -and [NativeProof]::GetWindow($guest.panel,4) -eq $hwnd -and [NativeProof]::GetParent($guest.child) -eq $guest.panel
    Start-Sleep -Seconds 7
    $proof.light_guest=Capture-Pixels $guest.child 'light-argus-guest'
    Capture-Owner $hwnd 'light-argus-owner'
    $proof.legible_light=$proof.light_guest.dark_under_130 -ge 0.01 -and $proof.light_guest.p01 -lt 150
    $proof.guest_pid=$guest.pid
    $proof.popup_chain=@(Window-Chain $guest.child)
    $proof.no_github_star_notice= !(Find-El $guest.child 'Star Argus on GitHub')
    # Focus the actual native guest search input. Prefer its own UIA element;
    # if unavailable, use the previously observed fixed toolbar bounds at top center.
    $edit=Find-El $guest.child 'Search name, PID, path or service' 'ControlType.Edit'
    if($edit){
        $eb=$edit.Current.BoundingRectangle;$x=[int]($eb.X+$eb.Width/2);$y=[int]($eb.Y+$eb.Height/2)
    }else{
        $gr=New-Object NativeProof+Rect;$null=[NativeProof]::GetWindowRect($guest.child,[ref]$gr)
        $x=[int](($gr.Left+$gr.Right)/2);$y=$gr.Top+23
    }
    $null=[NativeProof]::SetCursorPos($x,$y)
    [NativeProof]::mouse_event(2,0,0,0,[UIntPtr]::Zero);[NativeProof]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
    Start-Sleep -Milliseconds 250
    $focusPid=[NativeProof]::Pid([NativeProof]::GetForegroundWindow())
    if($focusPid -in @([NativeProof]::Pid($hwnd),[uint32]$guest.pid)){
        [System.Windows.Forms.SendKeys]::SendWait('bd-explorer-rf')
        Start-Sleep -Milliseconds 900
        $null=Capture-Pixels $guest.child 'argus-search-typed'
        $edit2=Find-El $guest.child 'Search name, PID, path or service|bd-explorer-rf' 'ControlType.Edit'
        if($edit2){
            $vp=$null
            if($edit2.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern,[ref]$vp)){$proof.argus_search_focus=$vp.Current.Value -eq 'bd-explorer-rf'}
        }
        [System.Windows.Forms.SendKeys]::SendWait('^a{BACKSPACE}')
        Start-Sleep -Milliseconds 500
    }
    # Clicking the SAME original explorer tab restores its unchanged folder.
    $originalTab=Find-El $hwnd ([regex]::Escape($beforeTabs[0])) 'ControlType.TabItem'
    if(Click-Element $hwnd $originalTab){
        Start-Sleep -Milliseconds 500
        $proof.same_explorer_tab_restores_files=(Parked $guest) -and @(Tab-Rows $hwnd).Count -eq $beforeTabs.Count -and [bool](Find-El $hwnd '^alpha-source\.asp$')
        Capture-Owner $hwnd 'same-explorer-tab-restored'
        # Create one additional ordinary workspace and transfer the same guest.
        $ownerPid=[NativeProof]::Pid($hwnd)
        $rootsBefore=@([NativeProof]::Windows($ownerPid,[IntPtr]::Zero)|Where-Object {[NativeProof]::Class($_) -eq 'GPUI::Window' -and [NativeProof]::GetWindow($_,4) -eq [IntPtr]::Zero})
        if((Focus-Owner $hwnd) -and (Send-OwnerKeys $hwnd '^n')){
            $second=[IntPtr]::Zero
            for($i=0;$i -lt 24;$i++){
                $roots=@([NativeProof]::Windows($ownerPid,[IntPtr]::Zero)|Where-Object {[NativeProof]::Class($_) -eq 'GPUI::Window' -and [NativeProof]::GetWindow($_,4) -eq [IntPtr]::Zero -and $_ -notin $rootsBefore})
                if($roots.Count){$second=$roots[0];break}
                Start-Sleep -Milliseconds 250
            }
            if($second -ne [IntPtr]::Zero){
                if(Click-Element $second (Find-El $second '^Task Manager$' 'ControlType.ListItem')){
                    $sg=Wait-Guest $second
                    $proof.second_workspace_same_guest=Same-Guest $guest $sg
                    Capture-Owner $second 'second-workspace-task-manager'
                    if(Click-Element $second (Find-El $second '^Close$' 'ControlType.Button')){
                        Start-Sleep -Milliseconds 900
                        $proof.second_owner_close_parks_guest=![NativeProof]::IsWindow($second) -and (Parked $guest)
                    }
                }else{$proof.limitations+='Second workspace Task Manager row not clickable'}
            }else{$proof.limitations+='Ctrl+N produced no additional visible workspace'}
        }
        if(Click-Element $hwnd (Find-El $hwnd '^Task Manager$' 'ControlType.ListItem')){
            $again=Wait-Guest $hwnd
            $proof.original_return_same_guest=Same-Guest $guest $again
        }
    }
    if(Click-Element $hwnd (Find-El $hwnd '^New tab$' 'ControlType.Button')){
        $newTabs=@(Tab-Rows $hwnd)
        $proof.explorer_plus_no_task_tab=$newTabs.Count -eq ($beforeTabs.Count+1) -and @($newTabs|Where-Object {$_ -eq 'Task Manager'}).Count -eq 0
        $proof.parked_after_plus=Parked $guest
        Capture-Owner $hwnd 'new-explorer-tab'
        $drive=Find-El $hwnd '^Temp \(D:\)$' 'ControlType.ListItem'
        if($drive -and (Click-Element $hwnd $drive)){
            Start-Sleep -Milliseconds 900
            $proof.drive_tree_opt_in_not_enabled_in_fixture=$true
            $proof.drive_selected_expansion=$false
            $driveBox=$drive.Current.BoundingRectangle
            $all=@(Elements $hwnd | Where-Object {$_.Current.ControlType.ProgrammaticName -eq 'ControlType.ListItem' -and !$_.Current.IsOffscreen})
            foreach($node in $all){
                try{
                    $nb=$node.Current.BoundingRectangle
                    if($nb.X -gt $driveBox.X+2 -and $nb.Right -le 235 -and $nb.Y -gt $driveBox.Y -and $node.Current.Name -eq 'a'){
                        $proof.drive_selected_expansion=$true;break
                    }
                }catch{}
            }
            Capture-Owner $hwnd 'drive-selected-children'
        }
        if(Click-Element $hwnd (Find-El $hwnd '^Task Manager$' 'ControlType.ListItem')){
            $again=Wait-Guest $hwnd
            $proof.same_guest_after_return=Same-Guest $guest $again
        }
    }
    # Native popup must not cover a GPUI dropdown while sidebar guest is active.
    if(Click-Element $hwnd (Find-El $hwnd '^Tab actions$' 'ControlType.Button')){
        Start-Sleep -Milliseconds 500
        $proof.menu_overlay_unoccluded=Parked $guest
        Capture-Owner $hwnd 'tab-actions-menu'
        $null=Send-OwnerKeys $hwnd '{ESC}'
        $null=Focus-Owner $hwnd
        Start-Sleep -Milliseconds 500
    }
    $drive=Find-El $hwnd '^Temp \(D:\)$|^Windows \(C:\)$' 'ControlType.ListItem'
    if(Click-Element $hwnd $drive $true){
        $proof.context_menu_guest_parked=Parked $guest
        Capture-Owner $hwnd 'drive-context-over-argus'
        $null=Send-OwnerKeys $hwnd '{ESC}'
        $null=Focus-Owner $hwnd
        Start-Sleep -Milliseconds 500
    }
    if(Click-Element $hwnd (Find-El $hwnd '^Settings$' 'ControlType.ListItem')){
        $proof.settings_unoccluded=Parked $guest
        Capture-Owner $hwnd 'settings-visible'
        if(Click-Element $hwnd (Find-El $hwnd '^Task Manager$' 'ControlType.ListItem')){
            $again=Wait-Guest $hwnd
            $proof.settings_return_same_guest=Same-Guest $guest $again
        }
    }
    # Move and resize the owner; popup must keep the pane inside the owner.
    $oldRect=New-Object NativeProof+Rect;$null=[NativeProof]::GetWindowRect($hwnd,[ref]$oldRect)
    $oldWidth=$oldRect.Right-$oldRect.Left;$oldHeight=$oldRect.Bottom-$oldRect.Top
    $desk=[System.Windows.Forms.SystemInformation]::VirtualScreen
    $nw=[Math]::Max(760,$oldWidth-90);$nh=[Math]::Max(540,$oldHeight-70)
    $nx=[Math]::Min($desk.Right-$nw,$oldRect.Left+25);$ny=[Math]::Min($desk.Bottom-$nh,$oldRect.Top+25)
    $null=[NativeProof]::SetWindowPos($hwnd,[IntPtr]::Zero,$nx,$ny,$nw,$nh,0x14)
    Start-Sleep -Seconds 2
    $or=New-Object NativeProof+Rect;$pr=New-Object NativeProof+Rect
    $null=[NativeProof]::GetWindowRect($hwnd,[ref]$or);$null=[NativeProof]::GetWindowRect($guest.panel,[ref]$pr)
    $proof.resized_owner=@($or.Left,$or.Top,$or.Right,$or.Bottom);$proof.resized_popup=@($pr.Left,$pr.Top,$pr.Right,$pr.Bottom)
    $proof.move_resize_tracks_owner=$pr.Left -ge $or.Left -and $pr.Top -ge $or.Top -and $pr.Right -le $or.Right -and $pr.Bottom -le $or.Bottom -and $pr.Right-$pr.Left -gt 100 -and $pr.Bottom-$pr.Top -gt 100
    Capture-Owner $hwnd 'resized-owner'
    $null=[NativeProof]::ShowWindow($hwnd,6);Start-Sleep -Milliseconds 900
    $proof.minimize_hides_popup=[NativeProof]::IsIconic($hwnd) -and (![NativeProof]::IsWindowVisible($guest.panel) -or [NativeProof]::Dwm($guest.panel,14) -gt 0)
    $null=[NativeProof]::ShowWindow($hwnd,9);$null=Focus-Owner $hwnd;Start-Sleep -Seconds 2
    $afterRestore=Wait-Guest $hwnd
    $proof.restore_same_guest=Same-Guest $guest $afterRestore
    Capture-Owner $hwnd 'restored-owner'
    # Another ordinary, non-topmost native window must cover the popup.
    $r=New-Object NativeProof+Rect;$null=[NativeProof]::GetWindowRect($guest.panel,[ref]$r)
    $cover=New-Object System.Windows.Forms.Form
    $cover.FormBorderStyle=[System.Windows.Forms.FormBorderStyle]::None;$cover.StartPosition=[System.Windows.Forms.FormStartPosition]::Manual
    $cw=$r.Right-$r.Left;$ch=$r.Bottom-$r.Top
    $cover.Location=New-Object Drawing.Point($r.Left,$r.Top);$cover.Size=New-Object Drawing.Size($cw,$ch)
    $cover.BackColor=[Drawing.Color]::FromArgb(42,105,170);$cover.TopMost=$false
    $cover.Show();$cover.Activate();$null=[NativeProof]::SetForegroundWindow($cover.Handle)
    for($i=0;$i -lt 10;$i++){[System.Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 100}
    if([NativeProof]::GetForegroundWindow() -eq $cover.Handle){
        $bmp=New-Object Drawing.Bitmap(1,1);$gr=[Drawing.Graphics]::FromImage($bmp)
        try{$gr.CopyFromScreen([int](($r.Left+$r.Right)/2),[int](($r.Top+$r.Bottom)/2),0,0,$bmp.Size);$c=$bmp.GetPixel(0,0);$proof.cover_center_rgb=@($c.R,$c.G,$c.B);$proof.ordinary_window_covers_popup=$c.R -eq 42 -and $c.G -eq 105 -and $c.B -eq 170}finally{$gr.Dispose();$bmp.Dispose()}
        $null=Capture-Pixels $cover.Handle 'ordinary-window-cover'
    }else{$proof.limitations+='Could not focus ordinary test cover window'}
    $cover.Hide();$cover.Close();$cover.Dispose();$cover=$null
    $null=Focus-Owner $hwnd
    # Closing the last real workspace normally must stop its private guest.
    $main.Refresh();$null=$main.CloseMainWindow()
    for($i=0;$i -lt 30;$i++){if(@(Argus-Guests|Where-Object Id -eq $guest.pid).Count -eq 0){break};Start-Sleep -Milliseconds 300}
    $proof.close_main_stops_guest=@(Argus-Guests|Where-Object Id -eq $guest.pid).Count -eq 0

    # Optional dark-mode probe: only within the disposable runner. Restore the
    # test user's theme values as well as its seeded fixture settings.
    if($proof.close_main_stops_guest){
        $null=$main.WaitForExit(10000)
        $profileDir=Join-Path $env:APPDATA 'bd-explorer-rf'
        $config=Join-Path $profileDir 'settings.toml'
        $priorConfig=Get-Content -LiteralPath $config -Raw
        $reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
        $prior=@{}
        if(Test-Path $reg){
            foreach($key in @('AppsUseLightTheme','SystemUsesLightTheme','SystemUseLightTheme')){
                $v=(Get-ItemProperty -Path $reg -Name $key -ErrorAction SilentlyContinue)
                if($v -and $v.PSObject.Properties[$key]){$prior[$key]=$v.$key}
            }
            try {
                Set-ItemProperty -LiteralPath $reg -Name AppsUseLightTheme -Value 0 -Type DWord
                if($prior.ContainsKey('SystemUsesLightTheme')){Set-ItemProperty -LiteralPath $reg -Name SystemUsesLightTheme -Value 0 -Type DWord}
                if($prior.ContainsKey('SystemUseLightTheme')){Set-ItemProperty -LiteralPath $reg -Name SystemUseLightTheme -Value 0 -Type DWord}
                ($priorConfig -replace '(?m)^theme\s*=\s*"[^"]+"','theme = "dark"') | Set-Content -LiteralPath $config -Encoding UTF8
                $exe=Join-Path $Target 'current\bd-explorer-rf.exe'
                $null=Start-Process -FilePath $exe -ArgumentList ('"'+$Fixture+'"')
                $dmain=$null
                for($i=0;$i -lt 40;$i++){
                    $d=@(Get-BDApps|Where-Object MainWindowHandle -ne ([IntPtr]::Zero)|Select-Object -First 1)
                    if($d.Count){$dmain=$d[0];break};Start-Sleep -Milliseconds 300
                }
                if($dmain -and (Click-Element $dmain.MainWindowHandle (Find-El $dmain.MainWindowHandle '^Task Manager$' 'ControlType.ListItem'))){
                    $dg=Wait-Guest $dmain.MainWindowHandle
                    if($dg){
                        Start-Sleep -Seconds 2
                        $proof.dark_guest=Capture-Pixels $dg.child 'dark-argus-guest'
                        $proof.dark_tested=$true
                        Capture-Owner $dmain.MainWindowHandle 'dark-argus-owner'
                    }
                }
                if($dmain -and !$dmain.HasExited){$null=$dmain.CloseMainWindow();if(!$dmain.WaitForExit(8000)){Stop-Process -Id $dmain.Id -Force}}
            }catch{$proof.limitations+=("Dark probe: "+$_.Exception.Message)}
            finally{
                foreach($key in @('AppsUseLightTheme','SystemUsesLightTheme','SystemUseLightTheme')){
                    if($prior.ContainsKey($key)){Set-ItemProperty -LiteralPath $reg -Name $key -Value $prior[$key] -ErrorAction SilentlyContinue}
                    elseif($key -eq 'AppsUseLightTheme'){Remove-ItemProperty -LiteralPath $reg -Name $key -ErrorAction SilentlyContinue}
                }
                foreach($darkOwn in @(Get-BDApps)){if(!$darkOwn.HasExited){$null=$darkOwn.CloseMainWindow();if(!$darkOwn.WaitForExit(6000)){Stop-Process -Id $darkOwn.Id -Force}}}
                $priorConfig|Set-Content -LiteralPath $config -Encoding UTF8
            }
        }
    }
}catch{$proof.failure=$_.Exception.Message}
finally{
    if($cover){$cover.Hide();$cover.Close();$cover.Dispose()}
    foreach($own in @(Get-BDApps)){if(!$own.HasExited){$null=$own.CloseMainWindow();if(!$own.WaitForExit(5000)){Stop-Process -Id $own.Id -Force}}}
    $proof | ConvertTo-Json -Depth 15 | Set-Content (Join-Path $OutputDirectory 'ui-proof.json') -Encoding UTF8
    Write-Host ($proof | ConvertTo-Json -Depth 15 -Compress)
}
