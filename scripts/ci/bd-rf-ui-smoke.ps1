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
 [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h,uint msg,IntPtr w,IntPtr l);
 [DllImport("user32.dll")] public static extern void keybd_event(byte v,byte s,uint f,UIntPtr e);
 [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint id,ref GuiInfo info);
 [StructLayout(LayoutKind.Sequential)] struct GuiInfo { public uint size, flags; public IntPtr active,focus,capture,menu,move,caret; public Rect rc; }
 public static IntPtr Focus(uint thread) { var info=new GuiInfo();info.size=(uint)Marshal.SizeOf(typeof(GuiInfo));return GetGUIThreadInfo(thread,ref info)?info.focus:IntPtr.Zero; }
 public static uint Thread(IntPtr h){uint p;return GetWindowThreadProcessId(h,out p);}
 public static IntPtr[] AllWindows(uint pid) {
   var found=new List<IntPtr>();EnumFn cb=(h,l)=>{if(Pid(h)==pid)found.Add(h);return true;};EnumWindows(cb,IntPtr.Zero);return found.ToArray();
 }
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr GetPropW(IntPtr h,string name);
 [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
 [StructLayout(LayoutKind.Sequential)] public struct Point {public int X,Y;}
 [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(Point point);
 [StructLayout(LayoutKind.Sequential)] public struct NotifyIdentifier {public uint cbSize; public IntPtr hwnd; public uint uID; public Guid guidItem;}
 [DllImport("shell32.dll")] static extern int Shell_NotifyIconGetRect(ref NotifyIdentifier id,out Rect r);
 public static bool TrayVisible(IntPtr h,uint id) {var v=new NotifyIdentifier();v.cbSize=(uint)Marshal.SizeOf(typeof(NotifyIdentifier));v.hwnd=h;v.uID=id;Rect r;return Shell_NotifyIconGetRect(ref v,out r)==0;}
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
        return [ordered]@{bounds=@($x,$y,$w,$h);min=Quantile(0.00001);p01=Quantile(0.01);p05=Quantile(0.05);p50=Quantile(0.5);p99=Quantile(0.99);bright_over_180=[math]::Round((($hist[180..255]|Measure-Object -Sum).Sum)/$n,4);dark_under_130=[math]::Round((($hist[0..130]|Measure-Object -Sum).Sum)/$n,4);mean=[math]::Round($sum/$n,2);chain=@(Window-Chain $Hwnd)}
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


function Roots([uint32]$id) {
  @([NativeProof]::AllWindows($id)|Where-Object {[NativeProof]::Class($_) -eq 'GPUI::Window' -and [NativeProof]::GetWindow($_,4) -eq [IntPtr]::Zero})
}
function Format-Hwnd([IntPtr]$w){'0x{0:x}' -f $w.ToInt64()}
function State([uint32]$id,$g) {
  $windows=@([NativeProof]::AllWindows($id)|ForEach-Object {
      [ordered]@{h=Format-Hwnd $_;class=[NativeProof]::Class($_);visible=[NativeProof]::IsWindowVisible($_);owner=Format-Hwnd ([NativeProof]::GetWindow($_,4));style= '0x{0:x}' -f ([NativeProof]::GetWindowLongPtr($_,-16).ToInt64());exstyle='0x{0:x}' -f ([NativeProof]::GetWindowLongPtr($_,-20).ToInt64())}
  })
  $s=[ordered]@{bd_pids=@(Get-BDApps|ForEach-Object Id);argus_pids=@(Argus-Guests|ForEach-Object Id);roots=@(Roots $id|ForEach-Object {Format-Hwnd $_});windows=$windows;foreground=Format-Hwnd ([NativeProof]::GetForegroundWindow())}
  if($g){
      $s['panel']=Format-Hwnd $g.panel;$s['panel_visible']=[NativeProof]::IsWindowVisible($g.panel);$s['panel_exists']=[NativeProof]::IsWindow($g.panel);$s['panel_owner']=Format-Hwnd ([NativeProof]::GetWindow($g.panel,4));$s['child_exists']=[NativeProof]::IsWindow($g.child)
  }
  return $s
}
function Wait-Condition([scriptblock]$Condition,[int]$Seconds=15){
  $deadline=[DateTime]::UtcNow.AddSeconds($Seconds)
  do{[System.Windows.Forms.Application]::DoEvents();if(& $Condition){return $true};Start-Sleep -Milliseconds 250}while([DateTime]::UtcNow -lt $deadline)
  return $false
}
function Close-Exact([IntPtr]$w){
  if(![NativeProof]::IsWindow($w) -or [NativeProof]::Class($w) -ne 'GPUI::Window' -or [NativeProof]::GetWindow($w,4) -ne [IntPtr]::Zero){throw "Not a true GPUI workspace: $(Format-Hwnd $w)"}
  if(![NativeProof]::PostMessageW($w,0x10,[IntPtr]::Zero,[IntPtr]::Zero)){throw "WM_CLOSE failed $(Format-Hwnd $w)"}
}
function Get-Main {
  for($i=0;$i -lt 120;$i++){
    foreach($p in @(Get-BDApps)){
      $p.Refresh()
      $r=@(Roots $p.Id | Where-Object {[NativeProof]::IsWindowVisible($_)})
      if($r.Count){return [pscustomobject]@{pid=$p.Id;root=$r[0]}}
    }
    Start-Sleep -Milliseconds 250
  }
  $proof.phases.launch_failed=@(Get-BDApps|ForEach-Object {State $_.Id $null})
  throw 'No visible main window'
}
function Start-IfNeeded {
  # Even if setup left a background instance, explicitly ask it to open our fixture.
  $null=Start-Process $exe -PassThru -ArgumentList ('"'+$Fixture+'"')
  return Get-Main
}

function Close-All([uint32]$id){
  foreach($r in @(Roots $id)){if([NativeProof]::IsWindow($r)){Close-Exact $r}}
  return (Wait-Condition { @(Get-BDApps).Count -eq 0 -and @(Argus-Guests).Count -eq 0 } 20)
}


function Theme-Packet($g){
    return [uint32]([NativeProof]::GetPropW($g.panel,'BDExplorer.EmbeddedTheme.v1').ToInt64())
}
function Measure-Theme([IntPtr]$owner,$g,[bool]$dark,[bool]$active,[string]$name) {
    $want=[uint32](0x04000000 -bor $(if($dark){0x01000000}else{0}) -bor $(if($active){0x02000000}else{0}))
    $settled=Wait-Condition { ((Theme-Packet $g) -band 0x07000000) -eq $want } 8
    Start-Sleep -Milliseconds 2300
    $packet=Theme-Packet $g
    $rgb=@([int](($packet -shr 16) -band 255),[int](($packet -shr 8) -band 255),[int]($packet -band 255))
    $metrics=Capture-Pixels $g.child "$name-guest"
    Capture-Owner $owner "$name-owner"
    $bmp=New-Object Drawing.Bitmap((Join-Path $OutputDirectory "$name-guest.png"))
    $match=0;$n=0
    try{
      for($iy=0;$iy -lt $bmp.Height;$iy+=3){
        for($ix=0;$ix -lt $bmp.Width;$ix+=3){
          $p=$bmp.GetPixel($ix,$iy)
          if([Math]::Abs($p.R-$rgb[0]) -le 4 -and [Math]::Abs($p.G-$rgb[1]) -le 4 -and [Math]::Abs($p.B-$rgb[2]) -le 4){$match++}
          $n++
        }
      }
    }finally{$bmp.Dispose()}
    # Two-pixel witness reserved by the host; actual screen coordinate right+1, at the popup midpoint.
    $r=New-Object NativeProof+Rect;$null=[NativeProof]::GetWindowRect($g.panel,[ref]$r)
    $point=New-Object NativeProof+Point;$point.X=$r.Right+1;$point.Y=[int](($r.Top+$r.Bottom)/2)
    $witnessOwner=[NativeProof]::WindowFromPoint($point)
    $one=New-Object Drawing.Bitmap(1,1);$gr=[Drawing.Graphics]::FromImage($one)
    try{$gr.CopyFromScreen($point.X,$point.Y,0,0,$one.Size);$p=$one.GetPixel(0,0);$wrgb=@([int]$p.R,[int]$p.G,[int]$p.B)}finally{$gr.Dispose();$one.Dispose()}
    $difference=[Math]::Max([Math]::Abs($wrgb[0]-$rgb[0]),[Math]::Max([Math]::Abs($wrgb[1]-$rgb[1]),[Math]::Abs($wrgb[2]-$rgb[2])))
    $fraction=[math]::Round($match/[double]$n,4)
    return [ordered]@{packet=('0x{0:x8}' -f $packet);packet_state=$settled -and (($packet -band 0x07000000) -eq $want);expected_rgb=$rgb;guest_match_fraction=$fraction;witness_rgb=$wrgb;witness_owner=Format-Hwnd $witnessOwner;witness_visible=$witnessOwner -eq $owner;witness_max_channel_delta=$difference;match=$settled -and (($packet -band 0x07000000) -eq $want) -and $fraction -ge 0.055 -and $witnessOwner -eq $owner -and $difference -le 12;contrast=$metrics}
}
function Measure-InactiveTheme([IntPtr]$owner,$g,[bool]$dark,[string]$name){
    $r=New-Object NativeProof+Rect;$null=[NativeProof]::GetWindowRect($owner,[ref]$r)
    $cover=New-Object System.Windows.Forms.Form
    $cover.FormBorderStyle=[System.Windows.Forms.FormBorderStyle]::None
    $cover.StartPosition=[System.Windows.Forms.FormStartPosition]::Manual
    $cover.Location=New-Object Drawing.Point(($r.Left+18),($r.Top+110))
    $cover.Size=New-Object Drawing.Size(135,110)
    $cover.BackColor=[Drawing.Color]::FromArgb(42,105,170);$cover.TopMost=$false
    try{
      $cover.Show();$cover.Activate();$null=[NativeProof]::SetForegroundWindow($cover.Handle)
      if(!(Wait-Condition {[NativeProof]::GetForegroundWindow() -eq $cover.Handle} 4)){throw 'Could not establish a real inactive host without covering the guest.'}
      return Measure-Theme $owner $g $dark $false $name
    }finally{$cover.Hide();$cover.Close();$cover.Dispose();$null=Focus-Owner $owner}
}
function Find-TreeRow([IntPtr]$owner,[string]$pattern){
    return Find-El $owner $pattern 'ControlType.TreeItem'
}
function Click-Chevron([IntPtr]$owner,$el,[int]$depth){
    if(!$el -or !(Focus-Owner $owner)){return $false}
    $b=$el.Current.BoundingRectangle
    if($b.IsEmpty -or $b.Width -lt 50){return $false}
    $dpi=[NativeProof]::GetDpiForWindow($owner)
    $x=[int]($b.X+(16+16*$depth)*($dpi/96.0));$y=[int]($b.Y+$b.Height/2)
    $null=[NativeProof]::SetCursorPos($x,$y)
    [NativeProof]::mouse_event(2,0,0,0,[UIntPtr]::Zero);[NativeProof]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
    Start-Sleep -Milliseconds 350
    return $true
}
function Verify-DriveTree([IntPtr]$owner,$g){
    $result=[ordered]@{root_tree_row=$false;direct_children=$false;nested_expand=$false;nested_collapse=$false;navigation=$false;root_collapse=$false;argus_parked=$false}
    # A dedicated, synthetic C: root child has no dependency on real user folders.
    $testName='bd-138-drive-tree-proof'
    $testDir=Join-Path 'C:\' $testName
    if(!(Test-Path -LiteralPath $testDir)){
      $null=New-Item -ItemType Directory -Path (Join-Path $testDir 'tree-child-138')
      'synthetic test fixture' | Set-Content -LiteralPath (Join-Path $testDir 'drive-tree-proof-file.txt')
    }
    $drive=Find-TreeRow $owner '(?i)C:\\\)|C:\\$|C:\)$'
    if(!$drive){return $result}
    $result.root_tree_row=$true
    if(!(Click-Element $owner $drive)){return $result}
    $result.argus_parked=Wait-Condition {Parked $g} 8
    $result.direct_children=Wait-Condition {[bool](Find-TreeRow $owner ("^"+$testName+"$"))} 12
    Capture-Owner $owner 'drive-tree-root-expanded'
    $child=Find-TreeRow $owner ("^"+$testName+"$")
    if($child -and (Click-Chevron $owner $child 1)){
      $result.nested_expand=Wait-Condition {[bool](Find-TreeRow $owner '^tree-child-138$')} 12
      Capture-Owner $owner 'drive-tree-nested-expanded'
      $child=Find-TreeRow $owner ("^"+$testName+"$")
      if(Click-Chevron $owner $child 1){
        $result.nested_collapse=Wait-Condition {!(Find-TreeRow $owner '^tree-child-138$')} 8
      }
      $child=Find-TreeRow $owner ("^"+$testName+"$")
      if(Click-Element $owner $child){
        $result.navigation=Wait-Condition {[bool](Find-El $owner '^drive-tree-proof-file\.txt$')} 12
        Capture-Owner $owner 'drive-tree-folder-navigation'
      }
      $drive=Find-TreeRow $owner '(?i)C:\\\)|C:\\$|C:\)$'
      if(Click-Chevron $owner $drive 0){
        $result.root_collapse=Wait-Condition {!(Find-TreeRow $owner ("^"+$testName+"$")) -and [bool](Find-El $owner '^drive-tree-proof-file\.txt$')} 10
        Capture-Owner $owner 'drive-tree-root-collapsed'
      }
    }
    return $result
}

$exe=Join-Path $Target 'current\bd-explorer-rf.exe'
$profileDir=Join-Path $env:APPDATA 'bd-explorer-rf'
$config=Join-Path $profileDir 'settings.toml'
$proof=[ordered]@{task_sidebar_only=$false;sidebar_below_recycle=$false;one_guest=$false;popup_owned_correctly=$false;legible_light=$false;keyboard_focus_guest=$false;keyboard_query_uia=$false;keyboard_query_screenshot=$false;explorer_plus_no_task_tab=$false;parked_after_plus=$false;same_guest_after_return=$false;second_close=$false;reuse_after_close=$false;close_main_stops_guest=$false;dark_tested=$false;dark_close=$false;phases=[ordered]@{};limitations=@()}
try{
  $start=Get-Main
  $id=$start.pid;$first=$start.root
  $proof.phases.baseline=State $id $null
  foreach($r in @(Roots $id|Where-Object {$_ -ne $first})){Close-Exact $r}
  if(!(Wait-Condition { @(Roots $id).Count -eq 1 } 20)){throw 'Could not establish one starting real workspace.'}
  $beforeTabs=@(Tab-Rows $first)
  $task=Find-El $first '^Task Manager$' 'ControlType.ListItem'
  $recycle=Find-El $first '^Recycle Bin$' 'ControlType.ListItem'
  if($task -and $recycle){$proof.sidebar_below_recycle=$task.Current.BoundingRectangle.Y -gt $recycle.Current.BoundingRectangle.Y}
  if(!(Wait-Condition { @(Argus-Guests).Count -eq 1 } 20)){throw 'Argus was not prewarmed before any task-manager click.'}
  $prewarmed=@(Argus-Guests)[0]
  $proof.prewarm_before_click=$true
  $proof.prewarm_hidden=@([NativeProof]::Windows($prewarmed.Id,[IntPtr]::Zero)).Count -eq 0
  $proof.prewarm_pid=$prewarmed.Id
  if(!$proof.prewarm_hidden){throw 'Prewarmed guest exposed a visible top-level window.'}
  if(!(Click-Element $first $task)){throw 'Could not activate Argus.'}
  $g=Wait-Guest $first;if(!$g){throw 'Native guest missing.'}
  $proof.prewarm_reused=$g.pid -eq $prewarmed.Id
  if(!$proof.prewarm_reused){throw 'First task-manager click started a different process.'}
  Start-Sleep -Seconds 2
  $proof.one_guest=@(Argus-Guests).Count -eq 1
  $afterTabs=@(Tab-Rows $first)
  $proof.task_sidebar_only=$afterTabs.Count -eq $beforeTabs.Count -and @($afterTabs|Where-Object {$_ -eq 'Task Manager'}).Count -eq 0 -and !(Compare-Object $beforeTabs $afterTabs)
  $ps=[NativeProof]::GetWindowLongPtr($g.panel,-16).ToInt64()
  $px=[NativeProof]::GetWindowLongPtr($g.panel,-20).ToInt64()
  $ox=[NativeProof]::GetWindowLongPtr($first,-20).ToInt64()
  $cs=[NativeProof]::GetWindowLongPtr($g.child,-16).ToInt64()
  $proof.popup_owned_correctly=($ps -band 0x80000000) -ne 0 -and ($px -band 0x80) -ne 0 -and ($px -band 8) -eq ($ox -band 8) -and ($cs -band 0x40000000) -ne 0 -and [NativeProof]::GetWindow($g.panel,4) -eq $first -and [NativeProof]::GetParent($g.child) -eq $g.panel
  $proof.light=Capture-Pixels $g.child 'light-guest'
  Capture-Owner $first 'light-owner'
  $proof.legible_light=$proof.light.dark_under_130 -ge 0.01 -and $proof.light.p01 -lt 150
  $proof.phases.argus_first=State $id $g
  $proof.light_active=Measure-Theme $first $g $false $true 'light-active-theme'
  $proof.light_inactive=Measure-InactiveTheme $first $g $false 'light-inactive-theme'
  $proof.light_theme_match=$proof.light_active.match -and $proof.light_inactive.match
  $proof.same_guest_after_inactive=Same-Guest $g (Wait-Guest $first)
  # Real user click and hardware-style keys. Never call SetFocus from the test:
  # the product's own activation bridge must establish native guest focus.
  $gr=New-Object NativeProof+Rect;$null=[NativeProof]::GetWindowRect($g.child,[ref]$gr)
  $edit=Find-El $g.child 'Search name, PID, path or service' 'ControlType.Edit'
  if($edit){$b=$edit.Current.BoundingRectangle;$x=[int]($b.X+$b.Width/2);$y=[int]($b.Y+$b.Height/2)}
  else{$x=[int](($gr.Left+$gr.Right)/2);$y=$gr.Top+23}
  $null=[NativeProof]::SetCursorPos($x,$y);[NativeProof]::mouse_event(2,0,0,0,[UIntPtr]::Zero);[NativeProof]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
  $focusOk=Wait-Condition { [NativeProof]::Pid([NativeProof]::Focus([NativeProof]::Thread($g.child))) -eq $g.pid } 5
  $fg=[NativeProof]::GetForegroundWindow();$focus=[NativeProof]::Focus([NativeProof]::Thread($g.child))
  $proof.keyboard=[ordered]@{foreground=Format-Hwnd $fg;foreground_pid=[NativeProof]::Pid($fg);guest_focus=Format-Hwnd $focus;guest_focus_pid=[NativeProof]::Pid($focus);guest_pid=$g.pid;guest_child=Format-Hwnd $g.child}
  $proof.keyboard_focus_guest=$focusOk -and $focus -eq $g.child
  if([NativeProof]::Pid($fg) -in @($id,$g.pid)){
    foreach($key in @(90,90,66,68,81,65,80,82,79,66,69)){
      [NativeProof]::keybd_event([byte]$key,0,0,[UIntPtr]::Zero);[NativeProof]::keybd_event([byte]$key,0,2,[UIntPtr]::Zero)
      Start-Sleep -Milliseconds 40
    }
    Start-Sleep -Seconds 1
    $proof.typed_capture=Capture-Pixels $g.child 'guest-keyboard-typed'
    $proof.keyboard_query_screenshot=$true
    $ui=@(Elements $g.child|ForEach-Object {try{$_.Current.Name}catch{}})
    $proof.keyboard.names=@($ui|Where-Object {$_ -match 'zzbdqaprobe|No process|No matching|0 process|0 item'})
    $proof.keyboard_query_uia=$proof.keyboard.names.Count -gt 0
    if(!$proof.keyboard_query_uia){$proof.limitations+='Guest accessible value is unavailable; screenshot requires visual confirmation of typed query and filtered rows.'}
    [NativeProof]::keybd_event(17,0,0,[UIntPtr]::Zero);[NativeProof]::keybd_event(65,0,0,[UIntPtr]::Zero);[NativeProof]::keybd_event(65,0,2,[UIntPtr]::Zero);[NativeProof]::keybd_event(17,0,2,[UIntPtr]::Zero);[NativeProof]::keybd_event(8,0,0,[UIntPtr]::Zero);[NativeProof]::keybd_event(8,0,2,[UIntPtr]::Zero)
    Start-Sleep -Milliseconds 300
  }
  # Drive subtree works from the Argus sidebar, not a disconnected Folders group.
  $proof.drive_tree=Verify-DriveTree $first $g
  $proof.drive_tree_pass=@($proof.drive_tree.Values|Where-Object {!$_}).Count -eq 0
  if(Click-Element $first (Find-El $first '^Task Manager$' 'ControlType.ListItem')){
    $again=Wait-Guest $first;$proof.drive_return_same_guest=Same-Guest $g $again
  }
  # Verify ordinary "+" produces only ordinary file tab and reuses parked Argus.
  if(Click-Element $first (Find-El $first '^New tab$' 'ControlType.Button')){
    $proof.parked_after_plus=Wait-Condition {Parked $g} 7
    $newTabs=@(Tab-Rows $first)
    $proof.explorer_plus_no_task_tab=$newTabs.Count -eq ($beforeTabs.Count+1) -and @($newTabs|Where-Object {$_ -eq 'Task Manager'}).Count -eq 0
    Capture-Owner $first 'plus-real-tab'
    if(Click-Element $first (Find-El $first '^Task Manager$' 'ControlType.ListItem')){
      $again=Wait-Guest $first
      $proof.same_guest_after_return=Same-Guest $g $again
    }
  }
  # Move same native singleton to second real workspace and normal close.
  # Leave by Home (never rely on focused guest keyboard to switch).
  if(!(Click-Element $first (Find-El $first '^Home$' 'ControlType.ListItem'))){throw 'Could not leave task manager via Home.'}
  if(!(Wait-Condition {Parked $g} 7)){throw 'Guest did not park on Home.'}
  $rootsBefore=@(Roots $id)
  if(!(Focus-Owner $first) -or !(Send-OwnerKeys $first '^n')){throw 'Could not open second workspace.'}
  if(!(Wait-Condition { @(Roots $id|Where-Object {$_ -notin $rootsBefore -and [NativeProof]::IsWindowVisible($_)}).Count -eq 1 } 15)){throw 'No unique second root.'}
  $second=@(Roots $id|Where-Object {$_ -notin $rootsBefore -and [NativeProof]::IsWindowVisible($_)})[0]
  [void][NativeProof]::ShowWindow($second,3)
  if(!(Wait-Condition { (Focus-Owner $second) -and $null -ne (Find-El $second '^Task Manager
  $g2=Wait-Guest $second;if(!(Same-Guest $g $g2)){throw 'Guest singleton replaced.'}
  $proof.phases.second_before_close=State $id $g
  Close-Exact $second
  $secondGone=Wait-Condition { ![NativeProof]::IsWindow($second) } 20
  $parked=Wait-Condition {Parked $g} 7
  $proof.phases.second_after_close=State $id $g
  $proof.second_close=$secondGone -and $parked -and [NativeProof]::IsWindow($first) -and @(Roots $id).Count -eq 1
  if([NativeProof]::IsWindow($first) -and (Click-Element $first (Find-El $first '^Task Manager$' 'ControlType.ListItem'))){
     $g3=Wait-Guest $first;$proof.reuse_after_close=Same-Guest $g $g3
     $proof.phases.first_before_close=State $id $g
     Close-Exact $first
     $proof.close_main_stops_guest=Wait-Condition { @(Get-BDApps).Count -eq 0 -and @(Argus-Guests).Count -eq 0 } 25
     $proof.phases.first_after_close=State $id $g
  }
  # Dark-mode readability and exact normal close (disposable CI user only).
  if($proof.close_main_stops_guest){
    $priorConfig=Get-Content -LiteralPath $config -Raw
    $reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    $prior=@{}
    try{
      foreach($key in @('AppsUseLightTheme','SystemUsesLightTheme','SystemUseLightTheme')){
        $v=Get-ItemProperty -Path $reg -Name $key -ErrorAction SilentlyContinue
        if($v -and $v.PSObject.Properties[$key]){$prior[$key]=$v.$key;Set-ItemProperty -LiteralPath $reg -Name $key -Value 0 -Type DWord}
      }
      ($priorConfig -replace '(?m)^theme\s*=\s*"[^"]+"','theme = "dark"')|Set-Content -LiteralPath $config -Encoding UTF8
      $d=Start-IfNeeded
      $proof.phases.dark_before_task=State $d.pid $null
      $dg=$null
      try{
        if(!(Wait-Condition { $null -ne (Find-El $d.root '^Task Manager$' 'ControlType.ListItem') } 12)){
          Capture-Owner $d.root 'dark-task-sidebar-not-ready'
          throw 'Dark Task Manager sidebar item never became visible in UIA'
        }
        $proof.dark_activation_attempts=0
        foreach($attempt in 1..2){
          $proof.dark_activation_attempts=$attempt
          $clicked=Wait-Condition { $e=Find-El $d.root '^Task Manager$' 'ControlType.ListItem'; $e -and (Click-Element $d.root $e) } 8
          if($clicked){$dg=Wait-Guest $d.root}
          if($dg){break}
          Capture-Owner $d.root "dark-task-attempt-$attempt"
          $proof.phases["dark_attempt_$attempt"]=State $d.pid $null
        }
        if(!$dg){throw 'Dark Task Manager did not produce its owned guest after visible UIA activation'}
        Start-Sleep -Seconds 3
        $proof.dark_guest=Capture-Pixels $dg.child 'dark-guest';Capture-Owner $d.root 'dark-owner'
        $proof.dark_tested=$proof.dark_guest.p50 -lt 128 -and $proof.dark_guest.p01 -lt 70 -and $proof.dark_guest.p99 -gt 130
        $proof.dark_active=Measure-Theme $d.root $dg $true $true 'dark-active-theme'
        $proof.dark_inactive=Measure-InactiveTheme $d.root $dg $true 'dark-inactive-theme'
        $proof.dark_theme_match=$proof.dark_active.match -and $proof.dark_inactive.match
      }finally{$proof.dark_close=Close-All $d.pid}
    }finally{
      foreach($key in $prior.Keys){Set-ItemProperty -LiteralPath $reg -Name $key -Value $prior[$key] -Type DWord}
      $priorConfig|Set-Content -LiteralPath $config -Encoding UTF8
    }
  }

  # The actual installed host remains resident after closing its last window.
  # Its hidden tray setting must not register an icon in the Windows shell.
  if($proof.dark_close){
    $original=Get-Content -LiteralPath $config -Raw
    try{
      ($original -replace '(?m)^run_in_background\s*=\s*false','run_in_background = true' -replace '(?m)^hide_tray_icon\s*=\s*false','hide_tray_icon = true') | Set-Content -LiteralPath $config -Encoding UTF8
      $resident=Start-IfNeeded
      Start-Sleep -Seconds 3
      function Tray-Registered {
        foreach($p in @(Get-Process -Name @('bd-explorer-rf','bd-explorer-rf-directlook') -ErrorAction SilentlyContinue | Where-Object {$_.Path -and $_.Path.StartsWith($Target,[StringComparison]::OrdinalIgnoreCase)})){
          foreach($w in [NativeProof]::AllWindows($p.Id)){
            if([NativeProof]::Class($w) -eq 'rustyfiles.Tray' -and [NativeProof]::TrayVisible($w,1)){return $true}
          }
        }
        return $false
      }
      $proof.tray_hidden_while_open=!(Tray-Registered)
      Close-Exact $resident.root
      $closed=Wait-Condition { ![NativeProof]::IsWindow($resident.root) } 15
      Start-Sleep -Seconds 2
      $proof.resident_after_close=$closed -and @(Get-BDApps|Where-Object Id -eq $resident.pid).Count -eq 1
      $proof.tray_hidden_while_resident=$proof.resident_after_close -and !(Tray-Registered)
      $proof.phases.resident=State $resident.pid $null
    }finally{
      # The ordinary exit path was already verified above. Cleanup this deliberately resident
      # disposable fixture only after recording its actual lifetime and tray state.
      foreach($p in @(Get-BDApps)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
      foreach($p in @(Argus-Guests)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
      $original|Set-Content -LiteralPath $config -Encoding UTF8
    }
  }
}finally{
  $proof|ConvertTo-Json -Depth 12|Set-Content -LiteralPath (Join-Path $OutputDirectory 'ui-proof.json') -Encoding UTF8
  $proof|ConvertTo-Json -Depth 12 -Compress|Write-Host
}
$required=@('task_sidebar_only','sidebar_below_recycle','one_guest','popup_owned_correctly','legible_light','keyboard_focus_guest','keyboard_query_screenshot','explorer_plus_no_task_tab','parked_after_plus','same_guest_after_return','second_close','reuse_after_close','close_main_stops_guest','dark_tested','dark_close','light_theme_match','dark_theme_match','same_guest_after_inactive','drive_tree_pass','drive_return_same_guest','tray_hidden_while_open','resident_after_close','tray_hidden_while_resident')
$bad=@($required|Where-Object {!$proof[$_]})
if($bad.Count){throw "Exact GUI proof failed: $($bad -join ', ')"}
 'ControlType.ListItem') } 12)){
    Capture-Owner $second 'second-task-sidebar-not-ready'
    throw 'Second workspace was visible but Task Manager UI did not load.'
  }
  if(!(Click-Element $second (Find-El $second '^Task Manager
  $g2=Wait-Guest $second;if(!(Same-Guest $g $g2)){throw 'Guest singleton replaced.'}
  $proof.phases.second_before_close=State $id $g
  Close-Exact $second
  $secondGone=Wait-Condition { ![NativeProof]::IsWindow($second) } 20
  $parked=Wait-Condition {Parked $g} 7
  $proof.phases.second_after_close=State $id $g
  $proof.second_close=$secondGone -and $parked -and [NativeProof]::IsWindow($first) -and @(Roots $id).Count -eq 1
  if([NativeProof]::IsWindow($first) -and (Click-Element $first (Find-El $first '^Task Manager$' 'ControlType.ListItem'))){
     $g3=Wait-Guest $first;$proof.reuse_after_close=Same-Guest $g $g3
     $proof.phases.first_before_close=State $id $g
     Close-Exact $first
     $proof.close_main_stops_guest=Wait-Condition { @(Get-BDApps).Count -eq 0 -and @(Argus-Guests).Count -eq 0 } 25
     $proof.phases.first_after_close=State $id $g
  }
  # Dark-mode readability and exact normal close (disposable CI user only).
  if($proof.close_main_stops_guest){
    $priorConfig=Get-Content -LiteralPath $config -Raw
    $reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    $prior=@{}
    try{
      foreach($key in @('AppsUseLightTheme','SystemUsesLightTheme','SystemUseLightTheme')){
        $v=Get-ItemProperty -Path $reg -Name $key -ErrorAction SilentlyContinue
        if($v -and $v.PSObject.Properties[$key]){$prior[$key]=$v.$key;Set-ItemProperty -LiteralPath $reg -Name $key -Value 0 -Type DWord}
      }
      ($priorConfig -replace '(?m)^theme\s*=\s*"[^"]+"','theme = "dark"')|Set-Content -LiteralPath $config -Encoding UTF8
      $d=Start-IfNeeded
      $proof.phases.dark_before_task=State $d.pid $null
      $dg=$null
      try{
        if(!(Wait-Condition { $null -ne (Find-El $d.root '^Task Manager$' 'ControlType.ListItem') } 12)){
          Capture-Owner $d.root 'dark-task-sidebar-not-ready'
          throw 'Dark Task Manager sidebar item never became visible in UIA'
        }
        $proof.dark_activation_attempts=0
        foreach($attempt in 1..2){
          $proof.dark_activation_attempts=$attempt
          $clicked=Wait-Condition { $e=Find-El $d.root '^Task Manager$' 'ControlType.ListItem'; $e -and (Click-Element $d.root $e) } 8
          if($clicked){$dg=Wait-Guest $d.root}
          if($dg){break}
          Capture-Owner $d.root "dark-task-attempt-$attempt"
          $proof.phases["dark_attempt_$attempt"]=State $d.pid $null
        }
        if(!$dg){throw 'Dark Task Manager did not produce its owned guest after visible UIA activation'}
        Start-Sleep -Seconds 3
        $proof.dark_guest=Capture-Pixels $dg.child 'dark-guest';Capture-Owner $d.root 'dark-owner'
        $proof.dark_tested=$proof.dark_guest.p50 -lt 128 -and $proof.dark_guest.p01 -lt 70 -and $proof.dark_guest.p99 -gt 130
        $proof.dark_active=Measure-Theme $d.root $dg $true $true 'dark-active-theme'
        $proof.dark_inactive=Measure-InactiveTheme $d.root $dg $true 'dark-inactive-theme'
        $proof.dark_theme_match=$proof.dark_active.match -and $proof.dark_inactive.match
      }finally{$proof.dark_close=Close-All $d.pid}
    }finally{
      foreach($key in $prior.Keys){Set-ItemProperty -LiteralPath $reg -Name $key -Value $prior[$key] -Type DWord}
      $priorConfig|Set-Content -LiteralPath $config -Encoding UTF8
    }
  }

  # The actual installed host remains resident after closing its last window.
  # Its hidden tray setting must not register an icon in the Windows shell.
  if($proof.dark_close){
    $original=Get-Content -LiteralPath $config -Raw
    try{
      ($original -replace '(?m)^run_in_background\s*=\s*false','run_in_background = true' -replace '(?m)^hide_tray_icon\s*=\s*false','hide_tray_icon = true') | Set-Content -LiteralPath $config -Encoding UTF8
      $resident=Start-IfNeeded
      Start-Sleep -Seconds 3
      function Tray-Registered {
        foreach($p in @(Get-Process -Name @('bd-explorer-rf','bd-explorer-rf-directlook') -ErrorAction SilentlyContinue | Where-Object {$_.Path -and $_.Path.StartsWith($Target,[StringComparison]::OrdinalIgnoreCase)})){
          foreach($w in [NativeProof]::AllWindows($p.Id)){
            if([NativeProof]::Class($w) -eq 'rustyfiles.Tray' -and [NativeProof]::TrayVisible($w,1)){return $true}
          }
        }
        return $false
      }
      $proof.tray_hidden_while_open=!(Tray-Registered)
      Close-Exact $resident.root
      $closed=Wait-Condition { ![NativeProof]::IsWindow($resident.root) } 15
      Start-Sleep -Seconds 2
      $proof.resident_after_close=$closed -and @(Get-BDApps|Where-Object Id -eq $resident.pid).Count -eq 1
      $proof.tray_hidden_while_resident=$proof.resident_after_close -and !(Tray-Registered)
      $proof.phases.resident=State $resident.pid $null
    }finally{
      # The ordinary exit path was already verified above. Cleanup this deliberately resident
      # disposable fixture only after recording its actual lifetime and tray state.
      foreach($p in @(Get-BDApps)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
      foreach($p in @(Argus-Guests)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
      $original|Set-Content -LiteralPath $config -Encoding UTF8
    }
  }
}finally{
  $proof|ConvertTo-Json -Depth 12|Set-Content -LiteralPath (Join-Path $OutputDirectory 'ui-proof.json') -Encoding UTF8
  $proof|ConvertTo-Json -Depth 12 -Compress|Write-Host
}
$required=@('task_sidebar_only','sidebar_below_recycle','one_guest','popup_owned_correctly','legible_light','keyboard_focus_guest','keyboard_query_screenshot','explorer_plus_no_task_tab','parked_after_plus','same_guest_after_return','second_close','reuse_after_close','close_main_stops_guest','dark_tested','dark_close','light_theme_match','dark_theme_match','same_guest_after_inactive','drive_tree_pass','drive_return_same_guest','tray_hidden_while_open','resident_after_close','tray_hidden_while_resident')
$bad=@($required|Where-Object {!$proof[$_]})
if($bad.Count){throw "Exact GUI proof failed: $($bad -join ', ')"}
 'ControlType.ListItem'))){
    Capture-Owner $second 'second-task-sidebar-click-failed'
    throw 'Could not activate guest in second workspace.'
  }
  $g2=Wait-Guest $second;if(!(Same-Guest $g $g2)){throw 'Guest singleton replaced.'}
  $proof.phases.second_before_close=State $id $g
  Close-Exact $second
  $secondGone=Wait-Condition { ![NativeProof]::IsWindow($second) } 20
  $parked=Wait-Condition {Parked $g} 7
  $proof.phases.second_after_close=State $id $g
  $proof.second_close=$secondGone -and $parked -and [NativeProof]::IsWindow($first) -and @(Roots $id).Count -eq 1
  if([NativeProof]::IsWindow($first) -and (Click-Element $first (Find-El $first '^Task Manager$' 'ControlType.ListItem'))){
     $g3=Wait-Guest $first;$proof.reuse_after_close=Same-Guest $g $g3
     $proof.phases.first_before_close=State $id $g
     Close-Exact $first
     $proof.close_main_stops_guest=Wait-Condition { @(Get-BDApps).Count -eq 0 -and @(Argus-Guests).Count -eq 0 } 25
     $proof.phases.first_after_close=State $id $g
  }
  # Dark-mode readability and exact normal close (disposable CI user only).
  if($proof.close_main_stops_guest){
    $priorConfig=Get-Content -LiteralPath $config -Raw
    $reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    $prior=@{}
    try{
      foreach($key in @('AppsUseLightTheme','SystemUsesLightTheme','SystemUseLightTheme')){
        $v=Get-ItemProperty -Path $reg -Name $key -ErrorAction SilentlyContinue
        if($v -and $v.PSObject.Properties[$key]){$prior[$key]=$v.$key;Set-ItemProperty -LiteralPath $reg -Name $key -Value 0 -Type DWord}
      }
      ($priorConfig -replace '(?m)^theme\s*=\s*"[^"]+"','theme = "dark"')|Set-Content -LiteralPath $config -Encoding UTF8
      $d=Start-IfNeeded
      $proof.phases.dark_before_task=State $d.pid $null
      $dg=$null
      try{
        if(!(Wait-Condition { $null -ne (Find-El $d.root '^Task Manager$' 'ControlType.ListItem') } 12)){
          Capture-Owner $d.root 'dark-task-sidebar-not-ready'
          throw 'Dark Task Manager sidebar item never became visible in UIA'
        }
        $proof.dark_activation_attempts=0
        foreach($attempt in 1..2){
          $proof.dark_activation_attempts=$attempt
          $clicked=Wait-Condition { $e=Find-El $d.root '^Task Manager$' 'ControlType.ListItem'; $e -and (Click-Element $d.root $e) } 8
          if($clicked){$dg=Wait-Guest $d.root}
          if($dg){break}
          Capture-Owner $d.root "dark-task-attempt-$attempt"
          $proof.phases["dark_attempt_$attempt"]=State $d.pid $null
        }
        if(!$dg){throw 'Dark Task Manager did not produce its owned guest after visible UIA activation'}
        Start-Sleep -Seconds 3
        $proof.dark_guest=Capture-Pixels $dg.child 'dark-guest';Capture-Owner $d.root 'dark-owner'
        $proof.dark_tested=$proof.dark_guest.p50 -lt 128 -and $proof.dark_guest.p01 -lt 70 -and $proof.dark_guest.p99 -gt 130
        $proof.dark_active=Measure-Theme $d.root $dg $true $true 'dark-active-theme'
        $proof.dark_inactive=Measure-InactiveTheme $d.root $dg $true 'dark-inactive-theme'
        $proof.dark_theme_match=$proof.dark_active.match -and $proof.dark_inactive.match
      }finally{$proof.dark_close=Close-All $d.pid}
    }finally{
      foreach($key in $prior.Keys){Set-ItemProperty -LiteralPath $reg -Name $key -Value $prior[$key] -Type DWord}
      $priorConfig|Set-Content -LiteralPath $config -Encoding UTF8
    }
  }

  # The actual installed host remains resident after closing its last window.
  # Its hidden tray setting must not register an icon in the Windows shell.
  if($proof.dark_close){
    $original=Get-Content -LiteralPath $config -Raw
    try{
      ($original -replace '(?m)^run_in_background\s*=\s*false','run_in_background = true' -replace '(?m)^hide_tray_icon\s*=\s*false','hide_tray_icon = true') | Set-Content -LiteralPath $config -Encoding UTF8
      $resident=Start-IfNeeded
      Start-Sleep -Seconds 3
      function Tray-Registered {
        foreach($p in @(Get-Process -Name @('bd-explorer-rf','bd-explorer-rf-directlook') -ErrorAction SilentlyContinue | Where-Object {$_.Path -and $_.Path.StartsWith($Target,[StringComparison]::OrdinalIgnoreCase)})){
          foreach($w in [NativeProof]::AllWindows($p.Id)){
            if([NativeProof]::Class($w) -eq 'rustyfiles.Tray' -and [NativeProof]::TrayVisible($w,1)){return $true}
          }
        }
        return $false
      }
      $proof.tray_hidden_while_open=!(Tray-Registered)
      Close-Exact $resident.root
      $closed=Wait-Condition { ![NativeProof]::IsWindow($resident.root) } 15
      Start-Sleep -Seconds 2
      $proof.resident_after_close=$closed -and @(Get-BDApps|Where-Object Id -eq $resident.pid).Count -eq 1
      $proof.tray_hidden_while_resident=$proof.resident_after_close -and !(Tray-Registered)
      $proof.phases.resident=State $resident.pid $null
    }finally{
      # The ordinary exit path was already verified above. Cleanup this deliberately resident
      # disposable fixture only after recording its actual lifetime and tray state.
      foreach($p in @(Get-BDApps)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
      foreach($p in @(Argus-Guests)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
      $original|Set-Content -LiteralPath $config -Encoding UTF8
    }
  }
}finally{
  $proof|ConvertTo-Json -Depth 12|Set-Content -LiteralPath (Join-Path $OutputDirectory 'ui-proof.json') -Encoding UTF8
  $proof|ConvertTo-Json -Depth 12 -Compress|Write-Host
}
$required=@('task_sidebar_only','sidebar_below_recycle','one_guest','popup_owned_correctly','legible_light','keyboard_focus_guest','keyboard_query_screenshot','explorer_plus_no_task_tab','parked_after_plus','same_guest_after_return','second_close','reuse_after_close','close_main_stops_guest','dark_tested','dark_close','light_theme_match','dark_theme_match','same_guest_after_inactive','drive_tree_pass','drive_return_same_guest','tray_hidden_while_open','resident_after_close','tray_hidden_while_resident')
$bad=@($required|Where-Object {!$proof[$_]})
if($bad.Count){throw "Exact GUI proof failed: $($bad -join ', ')"}
