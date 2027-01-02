# Actual Windows menu geometry from first visible frame through late Shell commands.
param([Parameter(Mandatory=$true)][string]$Target,[Parameter(Mandatory=$true)][string]$Fixture,[Parameter(Mandatory=$true)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing,UIAutomationClient,UIAutomationTypes
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class NativeProof {
 [DllImport("kernel32.dll")] public static extern ulong GetTickCount64();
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
 [DllImport("user32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)] static extern int GetWindowTextW(IntPtr h,StringBuilder b,int size);
 public static string Title(IntPtr h){var b=new StringBuilder(512);GetWindowTextW(h,b,512);return b.ToString();}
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
function Focus-Owner([IntPtr]$Owner) {
    $null=[NativeProof]::SetForegroundWindow($Owner)
    Start-Sleep -Milliseconds 150
    return [NativeProof]::Pid([NativeProof]::GetForegroundWindow()) -eq [NativeProof]::Pid($Owner)
}
function Wait-Condition([scriptblock]$Condition,[int]$Seconds=15){
  $deadline=[DateTime]::UtcNow.AddSeconds($Seconds)
  do{[System.Windows.Forms.Application]::DoEvents();if(& $Condition){return $true};Start-Sleep -Milliseconds 250}while([DateTime]::UtcNow -lt $deadline)
  return $false
}

function Check([string]$name,[bool]$pass){
  $proof.checks[$name]=$pass
  if(!$pass){throw "Menu geometry proof failed: $name"}
}
function MenuRects([IntPtr]$Main){
  foreach($w in [NativeProof]::Windows([NativeProof]::Pid($Main),[IntPtr]::Zero)){
    if($w -eq $Main -or [NativeProof]::Class($w) -ne 'GPUI::Window' -or [NativeProof]::Dwm($w,14) -gt 0){continue}
    $r=New-Object NativeProof+Rect
    if([NativeProof]::GetWindowRect($w,[ref]$r) -and ($r.Right-$r.Left) -ge 140 -and ($r.Right-$r.Left) -le 800 -and ($r.Bottom-$r.Top) -ge 40){
      [pscustomobject]@{hwnd=$w;box=@($r.Left,$r.Top,$r.Right,$r.Bottom)}
    }
  }
}
function Capture-Menu($m,[string]$name){
  if(!$m){throw "No popup for $name"}
  $b=$m.box;$bmp=[Drawing.Bitmap]::new($b[2]-$b[0],$b[3]-$b[1])
  try{$g=[Drawing.Graphics]::FromImage($bmp);try{$g.CopyFromScreen($b[0],$b[1],0,0,$bmp.Size)}finally{$g.Dispose()};$bmp.Save((Join-Path $OutputDirectory "$name.png"),[Drawing.Imaging.ImageFormat]::Png)}
  finally{$bmp.Dispose()}
}
function Left-Click($row){
  $b=$row.Current.BoundingRectangle
  $null=[NativeProof]::SetCursorPos([int]($b.Left+$b.Width/2),[int]($b.Top+$b.Height/2))
  [NativeProof]::mouse_event(2,0,0,0,[UIntPtr]::Zero);[NativeProof]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
}
function Log-Lines{
  if(Test-Path -LiteralPath $env:BD_QA_MENU_LOG){Get-Content -LiteralPath $env:BD_QA_MENU_LOG -ErrorAction SilentlyContinue}
}
function Run-Menu([IntPtr]$Main,[string]$Name,[string]$Caption,[string]$Mode,[bool]$Edge=$false){
  Check "$Name-focus" (Focus-Owner $Main)
  $row=Find-El $Main $Caption
  Check "$Name-row" ([bool]$row)
  $b=$row.Current.BoundingRectangle
  $x=[int]($b.Left+$b.Width/2);$y=[int]($b.Top+$b.Height/2)
  $area=[System.Windows.Forms.Screen]::FromPoint([Drawing.Point]::new($x,$y)).WorkingArea
  Check "$Name-anchor-in-workarea" ($area.Contains($x,$y))
  if($Edge){Check "$Name-anchor-near-bottom" ($area.Bottom-$y -lt 240)}
  $before=@(Log-Lines).Count
  $null=[NativeProof]::SetCursorPos($x,$y)
  $clock=[Diagnostics.Stopwatch]::StartNew()
  [NativeProof]::mouse_event(8,0,0,0,[UIntPtr]::Zero);[NativeProof]::mouse_event(16,0,0,0,[UIntPtr]::Zero)
  $first=$null;$samples=[Collections.Generic.List[object]]::new()
  $until=if($Mode -eq 'slow'){3400}else{2100}
  do{
    $ms=@(MenuRects $Main)
    $menu=$null
    if($ms.Count){
      $menu=@($ms|Where-Object hwnd -eq ([NativeProof]::GetForegroundWindow())|Select-Object -First 1)[0]
      if(!$menu){$menu=$ms[0]}
    }
    if($menu){
      if(!$first){
        $first=[ordered]@{elapsed_ms=$clock.ElapsedMilliseconds;tick=[NativeProof]::GetTickCount64();hwnd=$menu.hwnd.ToInt64();box=$menu.box}
        $outX=if($menu.box[0]-$area.Left -gt 8){$area.Left+2}else{$area.Right-2}
        $null=[NativeProof]::SetCursorPos($outX,$area.Top+2)
      }
      $samples.Add([ordered]@{ms=$clock.ElapsedMilliseconds;hwnd=$menu.hwnd.ToInt64();box=$menu.box})
    } elseif($first){$samples.Add([ordered]@{ms=$clock.ElapsedMilliseconds;hwnd=0;box=@()})}
    Start-Sleep -Milliseconds 12
  }while($clock.ElapsedMilliseconds -lt $until)
  $events=@(Log-Lines|Select-Object -Skip $before)
  $proof.phases[$Name]=[ordered]@{anchor=@($x,$y);workarea=@($area.Left,$area.Top,$area.Right,$area.Bottom);first=$first;events=$events;samples=$samples}
  Check "$Name-first-popup" ($null -ne $first)
  $menu=@(MenuRects $Main|Where-Object {$_.hwnd.ToInt64() -eq $first.hwnd})[0]
  Capture-Menu $menu "$Name-root"
  Check "$Name-within-deadline" ($first.elapsed_ms -lt 1900)
  Check "$Name-long-observation" ($samples.Count -ge 15)
  Check "$Name-root-never-rebuilt-or-resized" (@($samples|Where-Object {$_.hwnd -ne $first.hwnd -or ($_.box -join ',') -ne ($first.box -join ',')}).Count -eq 0)
  Check "$Name-bounds-inside-monitor" ($first.box[0] -ge $area.Left -and $first.box[1] -ge $area.Top -and $first.box[2] -le $area.Right -and $first.box[3] -le $area.Bottom)
  $done=@($events|Where-Object {$_ -match "^$Mode,\d+,end,"}|ForEach-Object {[int64]($_.Split(',')[-1])})
  Check "$Name-real-delay-handler-ran" ($done.Count -gt 0)
  if($Mode -eq 'slow'){
    Check "$Name-slow-answer-after-first-frame" ($done[0] -gt $first.tick)
    Check "$Name-no-premature-partial-root" ($first.elapsed_ms -ge 1000)
    $dpi=[NativeProof]::GetDpiForWindow($menu.hwnd)/96
    $null=[NativeProof]::SetCursorPos([int]($menu.box[0]+45*$dpi),[int]($menu.box[3]-52*$dpi))
    Check "$Name-timeout-fallback-opens" (Wait-Condition { @(MenuRects $Main).Count -ge 2 } 4)
    $after=@(MenuRects $Main)
    Check "$Name-fallback-root-still-stable" (@($after|Where-Object {$_.hwnd.ToInt64() -eq $first.hwnd -and ($_.box -join ',') -eq ($first.box -join ',')}).Count -eq 1)
    foreach($m in $after){Capture-Menu $m "$Name-fallback-$($m.hwnd.ToInt64())"}
  }else{Check "$Name-extension-ready-before-first-frame" ($done[-1] -le $first.tick)}
  for($i=0;$i -lt 2;$i++){
    if(@(MenuRects $Main).Count -eq 0){break}
    [NativeProof]::keybd_event(0x1b,0,0,[UIntPtr]::Zero);[NativeProof]::keybd_event(0x1b,0,2,[UIntPtr]::Zero)
    Start-Sleep -Milliseconds 180
  }
  Check "$Name-dismissed" (Wait-Condition { @(MenuRects $Main).Count -eq 0 } 5)
}
$proof=[ordered]@{checks=[ordered]@{};phases=[ordered]@{}}
$null=New-Item -ItemType Directory -Force -Path $OutputDirectory
$exe=Join-Path $Target 'current\bd-explorer-rf.exe'
$profile=(New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP ("bd-menu-layout-"+[guid]::NewGuid().ToString('N')))).FullName
$envNames=@('BD_EXPLORER_RF_CONFIG_DIR','RUSTYFILES_STATE_API','RUSTYFILES_MULTI_INSTANCE','BD_QA_MENU_LOG')
$old=@{};foreach($n in $envNames){$old[$n]=[Environment]::GetEnvironmentVariable($n,'Process')}
$env:BD_EXPLORER_RF_CONFIG_DIR=$profile;$env:RUSTYFILES_STATE_API='1';Remove-Item Env:RUSTYFILES_MULTI_INSTANCE -ErrorAction SilentlyContinue
$env:BD_QA_MENU_LOG=Join-Path $profile 'shell-delay.csv'
# An already-elevated, disposable GitHub-hosted runner can ignore HKCU COM
# registration entirely. Register only these unique QA classes for this job there.
# Never request elevation or touch machine-wide settings on another computer.
$principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin=$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$hosted=($env:GITHUB_ACTIONS -eq 'true' -and $env:RUNNER_ENVIRONMENT -eq 'github-hosted')
$cls=if($hosted -and $isAdmin){'HKLM:\Software\Classes'}else{'HKCU:\Software\Classes'}
$proof.registration=[ordered]@{hive=$cls;already_admin=$isAdmin;github_hosted=$hosted;enable_lua=(Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name EnableLUA -ErrorAction SilentlyContinue);activation=[ordered]@{}}
$registered=[Collections.Generic.List[string]]::new()
try{
  $src=Join-Path $PSScriptRoot 'bd-rf-menu-delay-fixture.cpp';$dll=Join-Path $profile 'BDMenuLayoutFixture.dll'
  $vswhere=Join-Path ([Environment]::GetEnvironmentVariable('ProgramFiles(x86)')) 'Microsoft Visual Studio\Installer\vswhere.exe'
  $vs=& $vswhere -latest -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
  if(!$vs){throw 'No Visual C++ tools for test Shell extension'}
  $vc=Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat';$compile=Join-Path $profile 'build-fixture.cmd'
  @('@echo off',"call ""$vc""",'if errorlevel 1 exit /b 1',"cd /d ""$profile""","cl.exe /nologo /LD /EHsc /O2 /std:c++17 /DUNICODE /D_UNICODE /Fe:""$dll"" ""$src"" /link /EXPORT:DllGetClassObject /EXPORT:DllCanUnloadNow user32.lib ole32.lib uuid.lib")|Set-Content -LiteralPath $compile -Encoding ascii
  & cmd.exe /d /c $compile
  if($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $dll)){throw 'Test Shell extension compile failed'}
  $types=@(@{ext='.bdmenuready';prog='BDExplorerQA.MenuLayoutReady';guid='{23951756-4f5b-4dae-9de6-b8e5c0f0c570}'},@{ext='.bdmenuslow';prog='BDExplorerQA.MenuLayoutSlow';guid='{c92b7f13-36af-4ef1-b504-5cff73230a21}'})
  foreach($t in $types){
    $ext=Join-Path $cls $t.ext;$prog=Join-Path $cls $t.prog;$guid=Join-Path $cls "CLSID\$($t.guid)"
    foreach($hive in @('HKCU:\Software\Classes','HKLM:\Software\Classes')){
      foreach($relative in @($t.ext,$t.prog,"CLSID\$($t.guid)")){
        $key=Join-Path $hive $relative
        if(Test-Path -LiteralPath $key){throw "Unexpected pre-existing QA key $key"}
      }
    }
    $registered.Add($ext);$null=New-Item -Path $ext -Value $t.prog
    $registered.Add($prog);$null=New-Item -Path $prog -Force -Value 'BD layout QA only'
    $null=New-Item -Path (Join-Path $prog 'shell\open\command') -Force -Value 'cmd.exe /d /c exit 0'
    $null=New-Item -Path (Join-Path $prog 'shell\BDQAStaticMarker\command') -Force -Value 'cmd.exe /d /c exit 0'
    $null=Set-Item -LiteralPath (Join-Path $prog 'shell\BDQAStaticMarker') -Value 'BD QA static association marker'
    $null=New-Item -Path (Join-Path $prog 'shellex\ContextMenuHandlers\BDMenuLayoutFixture') -Force -Value $t.guid
    $registered.Add($guid);$null=New-Item -Path (Join-Path $guid 'InprocServer32') -Force -Value $dll
    $null=New-ItemProperty -LiteralPath (Join-Path $guid 'InprocServer32') -Name ThreadingModel -Value Apartment -Force
  }
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ShellChange {
    [DllImport("shell32.dll")] public static extern void SHChangeNotify(Int32 ev,UInt32 flags,IntPtr a,IntPtr b);
    [DllImport("ole32.dll")] static extern int CoCreateInstance(ref Guid clsid, IntPtr outer, uint ctx, ref Guid iid, out IntPtr obj);
    public static int ActivateContextMenu(Guid clsid) {
        Guid iid = new Guid("000214E4-0000-0000-C000-000000000046");
        IntPtr obj;
        int hr = CoCreateInstance(ref clsid, IntPtr.Zero, 1, ref iid, out obj);
        if (obj != IntPtr.Zero) Marshal.Release(obj);
        return hr;
    }
}
'@
  [ShellChange]::SHChangeNotify(0x08000000,0,[IntPtr]::Zero,[IntPtr]::Zero)
  # Distinguish COM activation from the Shell choosing this file-specific handler.
  # This process is separate from the tested application and does not query any menu.
  foreach($t in $types){
    $hr=[ShellChange]::ActivateContextMenu([guid]$t.guid)
    $proof.registration.activation[$t.prog]=('0x{0:X8}' -f ([int]$hr))
    Check "fixture-activation-$($t.prog)" ($hr -eq 0)
  }
  $dir=(New-Item -ItemType Directory -Path (Join-Path $profile 'files')).FullName
  'one'|Set-Content -LiteralPath (Join-Path $dir '01-ready.bdmenuready')
  'two'|Set-Content -LiteralPath (Join-Path $dir '02-ready.bdmenuready')
  'slow'|Set-Content -LiteralPath (Join-Path $dir '03-slow.bdmenuslow')
  $stamp=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  @('language = "en"','theme = "light"','animations = "off"','default_view = "details"','windows_file_explorer_theme = false','run_in_background = false','hide_tray_icon = true','name_index = false','catch_explorer_windows = false','state_api = true','quick_setup_closed = true','tips_off = true',"first_start_ms = $stamp",'tips_done = ["background"]','[menu]','properties = true','always_classic = false','shell_submenu = false','prepare_on_hover = false')|Set-Content -LiteralPath (Join-Path $profile 'settings.toml') -Encoding utf8NoBOM
  $null=Start-Process -FilePath $exe -ArgumentList ('"'+$dir+'"') -PassThru
  $script:root=[IntPtr]::Zero
  Check 'isolated-workspace-visible' (Wait-Condition {
    foreach($one in @(Get-Process -Name bd-explorer-rf -ErrorAction SilentlyContinue|Where-Object Path -eq $exe)){
      foreach($h in [NativeProof]::Windows($one.Id,[IntPtr]::Zero)){
        if([NativeProof]::Class($h) -eq 'GPUI::Window' -and (Find-El $h '^01-ready(?:\.bdmenuready)?$')){$script:root=$h;return $true}
      }
    }
    return $false
  } 30)
  Run-Menu $root 'cold-ready' '^01-ready(?:\.bdmenuready)?$' 'ready'
  Run-Menu $root 'warm-ready' '^01-ready(?:\.bdmenuready)?$' 'ready'
  Run-Menu $root 'slow-timeout' '^03-slow(?:\.bdmenuslow)?$' 'slow'
  Check 'multi-focus' (Focus-Owner $root)
  Left-Click (Find-El $root '^01-ready(?:\.bdmenuready)?$')
  [NativeProof]::keybd_event(0x11,0,0,[UIntPtr]::Zero)
  try{Left-Click (Find-El $root '^02-ready(?:\.bdmenuready)?$')}finally{[NativeProof]::keybd_event(0x11,0,2,[UIntPtr]::Zero)}
  Run-Menu $root 'multi-ready' '^02-ready(?:\.bdmenuready)?$' 'ready'
  $null=[NativeProof]::ShowWindow($root,9)
  Start-Sleep -Milliseconds 250
  $r=New-Object NativeProof+Rect;$null=[NativeProof]::GetWindowRect($root,[ref]$r)
  $row=(Find-El $root '^02-ready(?:\.bdmenuready)?$').Current.BoundingRectangle
  $screen=[System.Windows.Forms.Screen]::FromPoint([Drawing.Point]::new([int]($row.Left+$row.Width/2),[int]($row.Top+$row.Height/2))).WorkingArea
  $shift=[int]($screen.Bottom-115-($row.Top+$row.Height/2))
  $null=[NativeProof]::SetWindowPos($root,[IntPtr]::Zero,$r.Left,$r.Top+$shift,0,0,0x0001 -bor 0x0004)
  Start-Sleep -Milliseconds 400
  Run-Menu $root 'monitor-edge-ready' '^02-ready(?:\.bdmenuready)?$' 'ready' $true
  $proof.pass=$true
}finally{
  $proof|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $OutputDirectory 'menu-layout-proof.json') -Encoding utf8NoBOM
  $proof.checks|ConvertTo-Json -Compress|Write-Host
  if(Test-Path -LiteralPath $env:BD_QA_MENU_LOG){Copy-Item -LiteralPath $env:BD_QA_MENU_LOG -Destination (Join-Path $OutputDirectory 'menu-shell-delay.csv') -Force}
  foreach($p in @(Get-Process -Name bd-explorer-rf -ErrorAction SilentlyContinue|Where-Object Path -eq $exe)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
  foreach($key in $registered){Remove-Item -LiteralPath $key -Recurse -Force -ErrorAction SilentlyContinue}
  if('ShellChange' -as [type]){[ShellChange]::SHChangeNotify(0x08000000,0,[IntPtr]::Zero,[IntPtr]::Zero)}
  foreach($n in $envNames){[Environment]::SetEnvironmentVariable($n,$old[$n],'Process')}
}
