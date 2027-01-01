# Verify installed BD Explorer owned-popup lifecycle on a disposable Windows runner.
param()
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

function Read-UserRegistry([string]$Path, [string]$Value = '') {
  $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Path, $false)
  if ($null -eq $key) { return "$Path|$Value=<missing key>" }
  try {
    $valueData = $key.GetValue($Value, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    if ($null -eq $valueData) { return "$Path|$Value=<missing value>" }
    return "$Path|$Value=$valueData"
  } finally { $key.Dispose() }
}
function Get-ShellDefaults {
  $root = 'SOFTWARE\Classes'
  foreach ($class in @('Folder', 'Directory', 'Drive')) {
    Read-UserRegistry "$root\$class\shell"
    foreach ($verb in @('open', 'explore', 'opennewwindow')) {
      Read-UserRegistry "$root\$class\shell\$verb\command"
      Read-UserRegistry "$root\$class\shell\$verb\command" 'DelegateExecute'
    }
  }
  foreach ($suffix in @(
    'CLSID\{52205fd8-5dfb-447d-801a-d0b52f2e83e1}\shell\opennewwindow\command',
    'CLSID\{645FF040-5081-101B-9F08-00AA002F954E}\shell\open\command',
    'CLSID\{20D04FE0-3AEA-1069-A2D8-08002B30309D}\shell\open\command'
  )) {
    Read-UserRegistry "$root\$suffix"
    Read-UserRegistry "$root\$suffix" 'DelegateExecute'
  }
  foreach ($clsid in @('{DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7}', '{C0B4E2F3-BA21-4773-8DBA-335EC946EB8B}')) {
    Read-UserRegistry "$root\CLSID\$clsid\InprocServer32"
    Read-UserRegistry "$root\CLSID\$clsid\InprocServer32" 'ThreadingModel'
  }
  Read-UserRegistry 'Software\Microsoft\Windows NT\CurrentVersion\Winlogon' Shell
}

function Invoke-Wait([string]$File,[string[]]$Cli) {
    $p = Start-Process -FilePath $File -ArgumentList $Cli -PassThru
    if (!$p.WaitForExit(240000)) { throw "Timed out: $File" }
    if ($p.ExitCode) { throw "$File failed with $($p.ExitCode)" }
}
function Quote([string]$Path) { '"' + $Path + '"' }
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class BdLinkProperties {
  [StructLayout(LayoutKind.Sequential, Pack=4)]
  struct PropertyKey { public Guid fmtid; public uint pid; }
  [StructLayout(LayoutKind.Explicit, Size=24)]
  struct PropVariant { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }
  [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPropertyStore {
    [PreserveSig] int GetCount(out uint count);
    [PreserveSig] int GetAt(uint i, out PropertyKey key);
    [PreserveSig] int GetValue(ref PropertyKey key, out PropVariant pv);
    [PreserveSig] int SetValue(ref PropertyKey key, ref PropVariant pv);
    [PreserveSig] int Commit();
  }
  [DllImport("shell32.dll", CharSet=CharSet.Unicode)]
  static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr bind, uint flags, ref Guid iid, out IPropertyStore store);
  [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant pv);
  public static string AppId(string path) {
    Guid iid = typeof(IPropertyStore).GUID;
    IPropertyStore store;
    if (SHGetPropertyStoreFromParsingName(path, IntPtr.Zero, 0, ref iid, out store) != 0 || store == null) return "";
    try {
      PropertyKey key = new PropertyKey {fmtid=new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"),pid=5};
      PropVariant pv;
      if (store.GetValue(ref key, out pv) != 0) return "";
      try { return pv.vt==31 ? (Marshal.PtrToStringUni(pv.p) ?? "") : ""; }
      finally { PropVariantClear(ref pv); }
    } finally { Marshal.ReleaseComObject(store); }
  }
}
'@
function Get-OwnedLinks {
    $wsh = New-Object -ComObject WScript.Shell
    $shell = New-Object -ComObject Shell.Application
    foreach ($dir in @([Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop'))) {
        if (!$dir -or !(Test-Path -LiteralPath $dir)) { continue }
        foreach ($name in @('BD Explorer.lnk', 'BD 탐색기.lnk')) {
            $path = Join-Path $dir $name
            if (!(Test-Path -LiteralPath $path -PathType Leaf)) { continue }
            $link = $wsh.CreateShortcut($path)
            if ($link.TargetPath -notin @($exe, (Join-Path $target 'bd-explorer-rf.exe'))) { continue }
            $ns = $shell.NameSpace($dir)
            $entry = if ($ns) { $ns.ParseName($name) } else { $null }
            $id = if ($entry) { $entry.ExtendedProperty('System.AppUserModel.ID') } else { '' }
            if (!$id) { $id = [BdLinkProperties]::AppId($path) }
            [ordered]@{ path=$path; name=$name; target=$link.TargetPath; args=$link.Arguments; workdir=$link.WorkingDirectory; icon=$link.IconLocation; aumid=[string]$id }
        }
    }
}


$ErrorActionPreference='Stop'
$OutputDirectory=(New-Item -ItemType Directory 'close-proof' -Force).FullName
$target=Join-Path $env:LOCALAPPDATA 'bd-explorer-rf'
$installed=Join-Path $target 'current'
$exe=Join-Path $installed 'bd-explorer-rf.exe'
$profileDir=Join-Path $env:APPDATA 'bd-explorer-rf'
$config=Join-Path $profileDir 'settings.toml'
$fixture=(New-Item -ItemType Directory (Join-Path $env:RUNNER_TEMP 'bd-explorer-close-fixture')).FullName
Set-Content (Join-Path $fixture 'proof.txt') 'test fixture'
$before=@(Get-ShellDefaults)
$proof=[ordered]@{candidate_sha256='';source_test_tree='587872d524d47ddfdd2bdf8f4b2e523905dd4290';fresh_setup=$false;installed_payload_match=$false;repair_setup=$false;shell_defaults_unchanged=$false;second_close=$false;last_close=$false;dark=$false;search_input=$false;phases=[ordered]@{};limitations=@()}
function Assert-Shells {if(Compare-Object $before @(Get-ShellDefaults) -CaseSensitive){throw 'Shell defaults changed.'}}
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
  $null=Start-Process $exe -PassThru -ArgumentList (Quote $fixture)
  return Get-Main
}
function Assert-Config {
  $parsed=& python -c "import sys,tomllib,json; d=tomllib.load(open(sys.argv[1],'rb')); print(json.dumps({k:d.get(k) for k in ['run_in_background','theme','language','hide_tray_icon','catch_explorer_windows']}))" $config
  if($LASTEXITCODE){throw 'Could not parse settings'}
  $cfg=$parsed|ConvertFrom-Json
  if($cfg.run_in_background -ne $false -or $cfg.hide_tray_icon -ne $true -or $cfg.catch_explorer_windows -ne $false){throw "Unexpected isolated preferences $parsed"}
  return $cfg
}
function Close-All([uint32]$id){
  foreach($r in @(Roots $id)){if([NativeProof]::IsWindow($r)){Close-Exact $r}}
  return (Wait-Condition { @(Get-BDApps).Count -eq 0 -and @(Argus-Guests).Count -eq 0 } 20)
}
if((Test-Path $target) -or (Test-Path $profileDir)){throw 'Not a clean disposable fixture.'}
$null=New-Item -ItemType Directory $profileDir
$now=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
@('theme = "light"','language = "en"','default_view = "details"','restore_session = false','run_in_background = false','hide_tray_icon = true','catch_explorer_windows = false','name_index = true','auto_update = false','quick_setup_closed = true',"first_start_ms = $now",'tips_done = ["background"]') | Set-Content -LiteralPath $config -Encoding utf8NoBOM
$env:RUSTYFILES_INDEX_ROOTS=$fixture
$env:RUST_LOG='info'
$setup=(Get-Item 'candidate/BD-Explorer-1.3.7-x64-Setup.exe').FullName
$full=(Get-Item 'release-feed/bd-explorer-rf-1.3.7-full.nupkg').FullName
$proof.candidate_sha256=(Get-FileHash $setup -Algorithm SHA256).Hash.ToLowerInvariant()
if($proof.candidate_sha256 -cne '26837e70d72da2cd843d97dba4c6ab9c3439f79cccfdeb0db1b0a64125acde16' -or (Get-Item $setup).Length -ne 98483937){throw 'Setup identity mismatch.'}
if((Get-FileHash $full -Algorithm SHA256).Hash.ToLowerInvariant() -cne '9ea977ffefd65f53c5191643c02db646ffda5b5ff17ceb9def01cf47f488f84a'){throw 'Full package mismatch.'}
try{
  Invoke-Wait $setup @('--silent','--installto',(Quote $target),'--log',(Quote (Join-Path $OutputDirectory 'setup.log')))
  $proof.fresh_setup=(Get-Item $exe).VersionInfo.ProductVersion -match '^1\.3\.7(?:$|[.+-])'
  if(!$proof.fresh_setup){throw 'Fresh setup version mismatch.'}
  Assert-Shells
  # Every packed application payload file must match the exact installed bytes.
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip=[IO.Compression.ZipFile]::OpenRead($full)
  $matched=0
  try{
    foreach($entry in $zip.Entries){
      if($entry.FullName -notmatch '^lib/app/(.+)$' -or !$entry.Name){continue}
      $relative=$Matches[1]
      # Velopack consumes these three packaging-control files; they are not app payload.
      if($relative -in @('BD Explorer_ExecutionStub.exe','Squirrel.exe','sq.version')){continue}
      if($relative -match '(?:^|/)\.\.(?:/|$)'){throw 'Unexpected unsafe package path.'}
      $file=Join-Path $installed $relative
      if(!(Test-Path $file -PathType Leaf)){throw "Missing payload file $relative"}
      $sha=[Security.Cryptography.SHA256]::Create()
      try{$stream=$entry.Open();try{$digest=[Convert]::ToHexString($sha.ComputeHash($stream))}finally{$stream.Dispose()}}finally{$sha.Dispose()}
      if((Get-FileHash $file -Algorithm SHA256).Hash -cne $digest){throw "Installed bytes differ $relative"}
      $matched++
    }
  }finally{$zip.Dispose()}
  $proof.matched_files=$matched
  $proof.installed_payload_match=$matched -ge 12
  if(!$proof.installed_payload_match){throw "Expected app payload, compared $matched files."}
  $start=Start-IfNeeded
  $id=$start.pid;$first=$start.root
  $proof.phases.baseline=State $id $null
  if(!(Wait-Condition { @(Roots $id|Where-Object {[NativeProof]::IsWindowVisible($_)}).Count -gt 0 } 5)){throw 'Visible fixture did not settle.'}
  $proof.config=Assert-Config
  # Eliminate any automatically opened duplicate fixture windows through normal exact WM_CLOSE.
  foreach($r in @(Roots $id|Where-Object {$_ -ne $first})){Close-Exact $r}
  if(!(Wait-Condition { @(Roots $id).Count -eq 1 } 15)){throw 'Could not establish a single real workspace.'}
  $proof.phases.single_root=State $id $null
  $links=@(Get-OwnedLinks);$proof.links=$links
  if(!(Click-Element $first (Find-El $first '^Task Manager$' 'ControlType.ListItem'))){throw 'Could not select Task Manager.'}
  $g=Wait-Guest $first;if(!$g){throw 'Private guest missing.'}
  $proof.phases.argus_first=State $id $g
  Capture-Owner $first 'light-first'
  $proof.light=Capture-Pixels $g.child 'light-guest'
  # Click the actual guest field, then use hardware-style virtual key events.
  $gr=New-Object NativeProof+Rect;$null=[NativeProof]::GetWindowRect($g.child,[ref]$gr)
  $edit=Find-El $g.child 'Search name, PID, path or service' 'ControlType.Edit'
  if($edit){$b=$edit.Current.BoundingRectangle;$x=[int]($b.X+$b.Width/2);$y=[int]($b.Y+$b.Height/2)}
  else{$x=[int](($gr.Left+$gr.Right)/2);$y=$gr.Top+23}
  $null=[NativeProof]::SetCursorPos($x,$y);[NativeProof]::mouse_event(2,0,0,0,[UIntPtr]::Zero);[NativeProof]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
  Start-Sleep -Milliseconds 250
  $fg=[NativeProof]::GetForegroundWindow()
  $focus=[NativeProof]::Focus([NativeProof]::Thread($g.child))
  $proof.keyboard=[ordered]@{foreground=Format-Hwnd $fg;foreground_pid=[NativeProof]::Pid($fg);guest_focus=Format-Hwnd $focus;guest_focus_pid=[NativeProof]::Pid($focus)}
  if([NativeProof]::Pid($fg) -in @($id,$g.pid)){
    foreach($key in @(90,90,66,68,81,65,80,82,79,66,69)){[NativeProof]::keybd_event([byte]$key,0,0,[UIntPtr]::Zero);[NativeProof]::keybd_event([byte]$key,0,2,[UIntPtr]::Zero)}
    Start-Sleep -Seconds 1
    $proof.typed_capture=Capture-Pixels $g.child 'guest-keyboard-typed'
    $ui=@(Elements $g.child|ForEach-Object {try{$_.Current.Name}catch{}})
    $proof.keyboard.names=@($ui|Where-Object {$_ -match 'zzbdqaprobe|No process|No matching|0 process|0 item'})
    $proof.search_input=$proof.keyboard.names.Count -gt 0
    [NativeProof]::keybd_event(17,0,0,[UIntPtr]::Zero);[NativeProof]::keybd_event(65,0,0,[UIntPtr]::Zero);[NativeProof]::keybd_event(65,0,2,[UIntPtr]::Zero);[NativeProof]::keybd_event(17,0,2,[UIntPtr]::Zero);[NativeProof]::keybd_event(8,0,0,[UIntPtr]::Zero);[NativeProof]::keybd_event(8,0,2,[UIntPtr]::Zero)
  }
  $tabs=@(Tab-Rows $first);if(!$tabs.Count){throw 'No real file tabs'}
  if(!(Click-Element $first (Find-El $first ([regex]::Escape($tabs[0])) 'ControlType.TabItem'))){throw 'Could not restore real tab.'}
  if(!(Parked $g)){throw 'Argus not parked when leaving sidebar.'}
  $rootBefore=@(Roots $id)
  if(!(Focus-Owner $first) -or !(Send-OwnerKeys $first '^n')){throw 'Could not open second workspace'}
  if(!(Wait-Condition { @(Roots $id|Where-Object {$_ -notin $rootBefore -and [NativeProof]::IsWindowVisible($_)}).Count -eq 1 } 15)){throw 'No unique new root'}
  $second=@(Roots $id|Where-Object {$_ -notin $rootBefore -and [NativeProof]::IsWindowVisible($_)})[0]
  if(!(Click-Element $second (Find-El $second '^Task Manager$' 'ControlType.ListItem'))){throw 'Could not activate Argus in second workspace.'}
  $g2=Wait-Guest $second
  if(!(Same-Guest $g $g2)){throw 'Second workspace replaced guest.'}
  $proof.phases.second_before_close=State $id $g
  Capture-Owner $second 'second-before-close'
  Close-Exact $second
  $secondGone=Wait-Condition { ![NativeProof]::IsWindow($second) } 20
  $parked=Wait-Condition { Parked $g } 5
  $proof.phases.second_after_close=State $id $g
  $proof.second_close=$secondGone -and $parked -and [NativeProof]::IsWindow($first) -and @(Roots $id).Count -eq 1
  if([NativeProof]::IsWindow($first)){Capture-Owner $first 'first-after-second-close'}
  if(!$proof.second_close){$proof.limitations+='Exact second close failed; see native windows state.'}
  if([NativeProof]::IsWindow($first) -and (Click-Element $first (Find-El $first '^Task Manager$' 'ControlType.ListItem'))){
     $g3=Wait-Guest $first;$proof.reuse_after_close=Same-Guest $g $g3
     $proof.phases.first_before_close=State $id $g
     Capture-Owner $first 'first-before-last-close'
     Close-Exact $first
     $proof.last_close=Wait-Condition { @(Get-BDApps).Count -eq 0 -and @(Argus-Guests).Count -eq 0 } 25
     $proof.phases.first_after_close=State $id $g
  }
  if(!$proof.second_close -or !$proof.last_close){throw 'Exact native close lifecycle did not pass.'}
  Assert-Shells
  # Candidate identical EXE repair after real process exited. Leaves no default shell changes.
  Invoke-Wait $setup @('--silent','--installto',(Quote $target),'--log',(Quote (Join-Path $OutputDirectory 'repair.log')))
  $proof.repair_setup=(Get-Item $exe).VersionInfo.ProductVersion -match '^1\.3\.7(?:$|[.+-])'
  if(!$proof.repair_setup){throw 'Setup repair failed'}
  Assert-Shells
  $repair=Start-IfNeeded
  if(!(Close-All $repair.pid)){throw 'Repair main failed to exit.'}
  $priorConfig=Get-Content $config -Raw
  $reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
  $prior=@{}
  try{
    foreach($key in @('AppsUseLightTheme','SystemUsesLightTheme','SystemUseLightTheme')){
      $v=Get-ItemProperty -Path $reg -Name $key -ErrorAction SilentlyContinue
      if($v -and $v.PSObject.Properties[$key]){$prior[$key]=$v.$key;Set-ItemProperty -Path $reg -Name $key -Value 0 -Type DWord}
    }
    ($priorConfig -replace '(?m)^theme\s*=\s*"[^"]+"','theme = "dark"')|Set-Content $config -Encoding utf8NoBOM
    $d=Start-IfNeeded
    if(Click-Element $d.root (Find-El $d.root '^Task Manager$' 'ControlType.ListItem')){
      $dg=Wait-Guest $d.root
      if($dg){Start-Sleep -Seconds 3;$proof.dark_guest=Capture-Pixels $dg.child 'dark-guest';Capture-Owner $d.root 'dark-owner';$proof.dark=$proof.dark_guest.p50 -lt 128 -and $proof.dark_guest.p01 -lt 70}
    }
    $proof.dark_close=Close-All $d.pid
  }finally{
    foreach($key in $prior.Keys){Set-ItemProperty -Path $reg -Name $key -Value $prior[$key] -Type DWord}
    $priorConfig|Set-Content $config -Encoding utf8NoBOM
  }
  Assert-Shells
  $proof.shell_defaults_unchanged=$true
}finally{
  $proof|ConvertTo-Json -Depth 12|Set-Content (Join-Path $OutputDirectory 'close-proof.json') -Encoding utf8NoBOM
  $proof|ConvertTo-Json -Depth 12|Write-Host
  if(Test-Path (Join-Path $profileDir 'rustyfiles.log')){Copy-Item (Join-Path $profileDir 'rustyfiles.log') $OutputDirectory}
  foreach($p in @(Get-BDApps)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
  foreach($p in @(Argus-Guests)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
}
if(!$proof.fresh_setup -or !$proof.installed_payload_match -or !$proof.repair_setup -or !$proof.second_close -or !$proof.last_close -or !$proof.shell_defaults_unchanged){throw 'Required exact candidate proof gate failed.'}
