# Verify reopening and Argus prewarm through real installed Windows GUI.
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



$proof=[ordered]@{checks=[ordered]@{};phases=[ordered]@{}}
$previousConfig=$env:BD_EXPLORER_RF_CONFIG_DIR
$previousState=$env:RUSTYFILES_STATE_API
$previousMulti=$env:RUSTYFILES_MULTI_INSTANCE
$profile=(New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP ("bd-reopen-" + [guid]::NewGuid().ToString('N')))).FullName
$settings=Join-Path $profile 'settings.toml'
$env:BD_EXPLORER_RF_CONFIG_DIR=$profile
$env:RUSTYFILES_STATE_API='1'
Remove-Item Env:RUSTYFILES_MULTI_INSTANCE -ErrorAction SilentlyContinue
$exe=Join-Path $Target 'current\bd-explorer-rf.exe'
$timer=[Diagnostics.Stopwatch]::StartNew()
function Check([string]$Name,[bool]$Pass){
  $proof.checks[$Name]=$Pass
  if(!$Pass){throw "Failed reopen proof: $Name"}
}
function Launch([string]$Arg=''){
  if($Arg){return Start-Process -FilePath $exe -ArgumentList $Arg -PassThru}
  return Start-Process -FilePath $exe -PassThru
}
function Snapshot {
  $stdout=Join-Path $profile 'state.json'
  $r=Start-Process -FilePath $exe -ArgumentList '--state' -PassThru -RedirectStandardOutput $stdout
  if(!$r.WaitForExit(3200)){Stop-Process -Id $r.Id -Force -ErrorAction SilentlyContinue;return}
  if($r.ExitCode){return}
  try {Get-Content -LiteralPath $stdout -Raw | ConvertFrom-Json -ErrorAction Stop}catch{}
}
function On-Page([string]$Kind,[string]$Path=''){
  $snap=Snapshot
  foreach($w in @($snap.windows)){
    if($null -eq $w){continue}
    $tab=$w.tabs[$w.active_tab]
    if($tab.kind -eq $Kind -and (!$Path -or $tab.path -ieq $Path)){return $true}
  }
  return $false
}
function Last-Window-Closed([IntPtr]$Root,[int]$HostId){
  Close-Exact $Root
  return Wait-Condition { ![NativeProof]::IsWindow($Root) -and @(Get-BDApps|Where-Object Id -eq $HostId).Count -eq 1 } 15
}
function Toggle-From-Settings([IntPtr]$Root,[bool]$Enable=$true){
  if(!(Focus-Owner $Root)){throw 'Could not focus the real settings window'}
  # The deep link paints a blue wash only on this exact setting. Settings cards
  # are not named in GPUI's UIA tree, so use the rendered highlight and real mouse.
  $direction=if($Enable){'on'}else{'off-ko'}
  $before="reopen-switch-before-$direction"
  Capture-Owner $Root $before
  $bmp=[Drawing.Bitmap]::FromFile((Join-Path $OutputDirectory "$before.png"))
  $dpi=[NativeProof]::GetDpiForWindow($Root)/96
  $top=-1;$bottom=-1;$bandTop=-1;$bandLast=-1
  try{
    $x0=[int]($bmp.Width*0.52)
    $x1=[int]($bmp.Width-55*$dpi)
    $samples=[math]::Floor(($x1-$x0)/7)+1
    for($y=[int](85*$dpi);$y -lt $bmp.Height;$y++){
      $hits=0
      for($x=$x0;$x -le $x1;$x+=7){
        $c=$bmp.GetPixel($x,$y)
        if($c.R -gt 100 -and ($c.B-$c.R) -ge 22 -and ($c.G-$c.R) -ge 10){$hits++}
      }
      if($hits -ge $samples*0.45){
        if($bandTop -lt 0){$bandTop=$y}
        $bandLast=$y
      }elseif($bandTop -ge 0 -and ($y-$bandLast) -gt 7*$dpi){
        if($bandLast-$bandTop -gt $bottom-$top){$top=$bandTop;$bottom=$bandLast}
        $bandTop=-1
      }
    }
    Check "toggle_visible_$direction" ($top -ge 0 -and ($bottom-$top) -ge 55*$dpi -and ($bottom-$top) -le 145*$dpi)
    $center=[int](($top+$bottom)/2)
    $edge=-1
    for($x=$bmp.Width-6;$x -gt $x1-12;$x--){
      $c=$bmp.GetPixel($x,$center)
      if($c.R -gt 100 -and ($c.B-$c.R) -ge 22 -and ($c.G-$c.R) -ge 10){$edge=$x;break}
    }
    if($edge -lt 0){throw 'Cannot locate the right edge of the marked setting'}
    $rect=New-Object NativeProof+Rect
    if(![NativeProof]::GetWindowRect($Root,[ref]$rect)){throw 'Settings window moved away'}
    $screen=[System.Windows.Forms.SystemInformation]::VirtualScreen
    $originX=[math]::Max($rect.Left,$screen.Left)
    $originY=[math]::Max($rect.Top,$screen.Top)
    $clickX=[int]($originX+$edge-36*$dpi)
    $clickY=[int]($originY+$center)
    $proof["toggle_click_$direction"]=@{x=$clickX;y=$clickY;band=@($top,$bottom);edge=$edge;dpi=$dpi}
  }finally{$bmp.Dispose()}
  $null=[NativeProof]::SetCursorPos($clickX,$clickY)
  [NativeProof]::mouse_event(2,0,0,0,[UIntPtr]::Zero)
  [NativeProof]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
  $wanted=if($Enable){'true'}else{'false'}
  $pattern="(?m)^open_home_on_reopen = $wanted$"
  Check "toggle_saved_from_gui_$direction" (Wait-Condition { (Get-Content -LiteralPath $settings -Raw) -match $pattern } 12)
  Capture-Owner $Root "settings-home-toggle-$direction"
}

try {
  $a=(New-Item -ItemType Directory -Path (Join-Path $profile 'first-fixture')).FullName
  $b=(New-Item -ItemType Directory -Path (Join-Path $profile 'explicit-fixture')).FullName
  'resident last folder' | Set-Content -LiteralPath (Join-Path $a 'saved-folder-proof.txt')
  'explicit launch path' | Set-Content -LiteralPath (Join-Path $b 'explicit-folder-proof.txt')
  $stamp=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  @(
    'language = "en"', 'theme = "light"', 'animations = "off"', 'run_in_background = true', 'hide_tray_icon = true',
    'name_index = false', 'catch_explorer_windows = false', 'state_api = true', 'startup = "continue"',
    'restore_session = true', 'reuse_window_on_launch = true', 'pages_in_new_tab = true',
    'quick_setup_closed = true', 'tips_off = true', "first_start_ms = $stamp", 'tips_done = ["background"]'
  )|Set-Content -LiteralPath $settings -Encoding utf8NoBOM

  $t0=$timer.ElapsedMilliseconds
  $p=Launch ('"'+$a+'"')
  $firstMs=$null;$warmMs=$null;$guest=$null;$flash=$false;$highwater=0
  do {
    $rw=@(Roots $p.Id|Where-Object {[NativeProof]::IsWindowVisible($_)})
    if($rw.Count -and !$firstMs){$firstMs=$timer.ElapsedMilliseconds-$t0}
    $guests=@(Argus-Guests)
    $highwater=[math]::Max($highwater,$guests.Count)
    if($guests.Count -eq 1){
      $guest=$guests[0]
      if(!$warmMs){$warmMs=$timer.ElapsedMilliseconds-$t0}
      if(@([NativeProof]::Windows($guest.Id,[IntPtr]::Zero)).Count -or [NativeProof]::Pid([NativeProof]::GetForegroundWindow()) -eq $guest.Id){$flash=$true}
    }
    Start-Sleep -Milliseconds 60
  }while($timer.ElapsedMilliseconds-$t0 -lt 20000 -and (!$warmMs -or $timer.ElapsedMilliseconds-$t0 -lt $warmMs+1750))
  $proof.first_window_ms=$firstMs
  $proof.argus_process_ms=$warmMs
  $proof.argus_pid=$guest.Id
  Check 'host_visible_before_hidden_argus' ($firstMs -and $warmMs -and $warmMs -gt $firstMs -and $highwater -eq 1 -and !$flash)
  $w=Get-Main
  $root=$w.root;$id=$w.pid
  Check 'explicit_cold_start_folder' (Wait-Condition { (On-Page 'folder' $a) -and (Find-El $root '^saved-folder-proof(?:\.txt)?$') } 20)
  Check 'close_window_not_host' (Last-Window-Closed $root $id)
  Check 'same_guest_resident' (@(Argus-Guests|Where-Object Id -eq $guest.Id).Count -eq 1)
  $null=Launch
  $w=Get-Main
  Check 'toggle_default_restores_last_folder' ($w.pid -eq $id -and (Wait-Condition { On-Page 'folder' $a } 15))
  Capture-Owner $w.root 'reopen-last-folder'

  $null=Launch '--settings=tabs/opening#open_home_on_reopen'
  Check 'settings_opened' (Wait-Condition {On-Page 'settings'} 15)
  Start-Sleep -Milliseconds 650
  Toggle-From-Settings $w.root
  Check 'closing_enabled_keeps_host' (Last-Window-Closed $w.root $id)
  $null=Launch
  $w=Get-Main
  Check 'toggle_on_reopens_home' ($w.pid -eq $id -and (Wait-Condition {On-Page 'home'} 15))
  Capture-Owner $w.root 'reopen-home'
  Check 'close_home_keeps_host' (Last-Window-Closed $w.root $id)
  $null=Launch ('"'+$b+'"')
  $w=Get-Main
  Check 'explicit_folder_wins_when_enabled' ($w.pid -eq $id -and (Wait-Condition { (On-Page 'folder' $b) -and (Find-El $w.root '^explicit-folder-proof(?:\.txt)?$') } 15))
  $forwarder=Launch
  Check 'visible_relaunch_handover_finished' ($forwarder.WaitForExit(10000) -and $forwarder.ExitCode -eq 0)
  Check 'visible_existing_window_is_not_reset' (Wait-Condition {On-Page 'folder' $b} 8)
  Check 'close_explicit_page_keeps_host' (Last-Window-Closed $w.root $id)
  $null=Launch '--win-e'
  $w=Get-Main
  Check 'win_e_reopen_honors_home' ($w.pid -eq $id -and (Wait-Condition {On-Page 'home'} 15))
  Check 'one_guest_after_all_reopens' (@(Argus-Guests).Count -eq 1 -and @(Argus-Guests)[0].Id -eq $guest.Id)

  Check 'last_window_closed_before_restart' (Last-Window-Closed $w.root $id)
  Stop-Process -Id $id -Force
  Check 'killed_host_job_cleans_up_guest' (Wait-Condition { @(Get-BDApps).Count -eq 0 -and @(Argus-Guests).Count -eq 0 } 20)
  Check 'home_setting_survives_process_restart' ((Get-Content -LiteralPath $settings -Raw) -match '(?m)^open_home_on_reopen = true$')
  # Switch the isolated fixture to Korean before the cold start and verify a
  # real click in the translated row can restore last-folder mode again.
  $cfg=Get-Content -LiteralPath $settings -Raw
  $cfg -replace '(?m)^language = "[^"]+"
}finally{
  $proof|ConvertTo-Json -Depth 7|Set-Content -LiteralPath (Join-Path $OutputDirectory 'reopen-proof.json') -Encoding utf8NoBOM
  $proof|ConvertTo-Json -Depth 7 -Compress|Write-Host
  foreach($p in @(Get-BDApps)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
  $env:BD_EXPLORER_RF_CONFIG_DIR=$previousConfig
  $env:RUSTYFILES_STATE_API=$previousState
  $env:RUSTYFILES_MULTI_INSTANCE=$previousMulti
}
, 'language = "ko-KR"' | Set-Content -LiteralPath $settings -Encoding utf8NoBOM
  $null=Launch
  $w=Get-Main
  Check 'cold_reopen_home' ($w.pid -ne $id -and (Wait-Condition {On-Page 'home'} 15))
  Check 'korean_ui_is_active' (Wait-Condition { [bool](Find-El $w.root '^작업 관리자
}finally{
  $proof|ConvertTo-Json -Depth 7|Set-Content -LiteralPath (Join-Path $OutputDirectory 'reopen-proof.json') -Encoding utf8NoBOM
  $proof|ConvertTo-Json -Depth 7 -Compress|Write-Host
  foreach($p in @(Get-BDApps)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
  $env:BD_EXPLORER_RF_CONFIG_DIR=$previousConfig
  $env:RUSTYFILES_STATE_API=$previousState
  $env:RUSTYFILES_MULTI_INSTANCE=$previousMulti
}
 'ControlType.ListItem') } 10)
  $null=Launch '--settings=tabs/opening#open_home_on_reopen'
  Check 'korean_settings_opened' (Wait-Condition {On-Page 'settings'} 15)
  Start-Sleep -Milliseconds 650
  Toggle-From-Settings $w.root $false
  $null=Launch ('"'+$a+'"')
  Check 'navigate_to_last_folder_again' (Wait-Condition {On-Page 'folder' $a} 15)
  Check 'close_after_switching_off' (Last-Window-Closed $w.root $w.pid)
  $null=Launch
  $again=Get-Main
  Check 'switch_off_restores_last_folder_again' ($again.pid -eq $w.pid -and (Wait-Condition {On-Page 'folder' $a} 15))
  $proof.pass=$true
}finally{
  $proof|ConvertTo-Json -Depth 7|Set-Content -LiteralPath (Join-Path $OutputDirectory 'reopen-proof.json') -Encoding utf8NoBOM
  $proof|ConvertTo-Json -Depth 7 -Compress|Write-Host
  foreach($p in @(Get-BDApps)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
  $env:BD_EXPLORER_RF_CONFIG_DIR=$previousConfig
  $env:RUSTYFILES_STATE_API=$previousState
  $env:RUSTYFILES_MULTI_INSTANCE=$previousMulti
}
