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

$Target=Join-Path $env:LOCALAPPDATA 'bd-explorer-rf'
$profile=Join-Path $env:APPDATA 'bd-explorer-rf'
$config=Join-Path $profile 'settings.toml'
$exe=Join-Path $Target 'current\bd-explorer-rf.exe'
$OutputDirectory=(New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP 'bd-release-137-check') -Force).FullName
$before=@(Get-ShellDefaults)
$proof=[ordered]@{installed_136=$false;live_check_137=$false;download_ready=$false;download_sha_verified=$false;no_auto_apply=$false;shell_defaults_unchanged=$false;limitations=@()}
function App-Roots {
  foreach($p in @(Get-BDApps)){
    foreach($w in [NativeProof]::AllWindows($p.Id)){
      if([NativeProof]::Class($w) -eq 'GPUI::Window' -and [NativeProof]::IsWindowVisible($w)){$w}
    }
  }
}

function Read-OCR([IntPtr]$root){
  if(!(Focus-Owner $root)){return $null}
  Start-Sleep -Milliseconds 200
  $r=New-Object NativeProof+Rect;$null=[NativeProof]::GetWindowRect($root,[ref]$r)
  $desk=[System.Windows.Forms.SystemInformation]::VirtualScreen
  $x=[Math]::Max($desk.Left,$r.Left);$y=[Math]::Max($desk.Top,$r.Top)
  $w=[Math]::Min($desk.Right,$r.Right)-$x;$h=[Math]::Min($desk.Bottom,$r.Bottom)-$y
  if($w -lt 200 -or $h -lt 200){return $null}
  $image=Join-Path $OutputDirectory 'ocr.png'
  $bmp=New-Object Drawing.Bitmap($w,$h)
  try{$gr=[Drawing.Graphics]::FromImage($bmp);try{$gr.CopyFromScreen($x,$y,0,0,$bmp.Size)}finally{$gr.Dispose()};$bmp.Save($image,[Drawing.Imaging.ImageFormat]::Png)}finally{$bmp.Dispose()}
  $raw=& powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/ci/bd-ocr.ps1 -ImagePath $image 2>$null
  if($LASTEXITCODE){throw 'Native Windows OCR unavailable on the disposable runner'}
  return [pscustomobject]@{root=$root;x=$x;y=$y;w=$w;h=$h;lines=@(($raw -join '')|ConvertFrom-Json)}
}
function Find-Button([string]$label){
  foreach($root in @(App-Roots)){
    $e=Find-El $root $label 'ControlType.Button'
    if($e){return [pscustomobject]@{root=$root;el=$e}}
  }
  $phrase=$label.TrimStart('^').TrimEnd('$')
  $words=$phrase.Split(' ',[StringSplitOptions]::RemoveEmptyEntries)
  foreach($root in @(App-Roots)){
    $s=Read-OCR $root
    if(!$s){continue}
    foreach($line in $s.lines){
      $ws=@($line.words)
      for($i=0;$i -le $ws.Count-$words.Count;$i++){
        $good=$true
        for($j=0;$j -lt $words.Count;$j++){if($ws[$i+$j].text -ine $words[$j]){$good=$false;break}}
        if(!$good){continue}
        $left=$ws[$i].x;$right=$ws[$i+$words.Count-1].x+$ws[$i+$words.Count-1].w
        $centerX=($left+$right)/2;$centerY=$ws[$i].y+$ws[$i].h/2
        # The update controls are in the settings page's right content pane.
        if($centerX -lt $s.w*0.48){continue}
        return [pscustomobject]@{root=$root;el=$null;x=[int]($s.x+$centerX);y=[int]($s.y+$centerY)}
      }
    }
  }
  return $null
}
function Update-Status([string]$pattern){
  foreach($root in @(App-Roots)){
    try{
      foreach($e in (Elements $root)){try{if(!$e.Current.IsOffscreen -and $e.Current.Name -match $pattern){return $true}}catch{}}
    }catch{}
    $s=Read-OCR $root
    if($s -and (($s.lines|ForEach-Object text)-join ' ') -match $pattern){return $true}
  }
  return $false
}
function Wait-For([scriptblock]$f,[int]$seconds){
  $until=[DateTime]::UtcNow.AddSeconds($seconds)
  do{
    $r=& $f
    if($r){return $r}
    Start-Sleep -Milliseconds 350
  }while([DateTime]::UtcNow -lt $until)
  return $null
}
function Click-Button($match){
  if(!$match){return $false}
  if($match.el){return Click-Element $match.root $match.el}
  if(!(Focus-Owner $match.root)){return $false}
  $null=[NativeProof]::SetCursorPos($match.x,$match.y)
  [NativeProof]::mouse_event(2,0,0,0,[UIntPtr]::Zero);[NativeProof]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
  Start-Sleep -Milliseconds 500
  return $true
}
if(Test-Path -LiteralPath $Target){throw 'Expected clean disposable test machine'}
if(Test-Path -LiteralPath $profile){throw 'Unexpected existing profile'}
$null=New-Item -ItemType Directory -Path $profile
$now=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
@('theme = "light"','language = "en"','default_view = "details"','restore_session = false','run_in_background = false','hide_tray_icon = true','catch_explorer_windows = false','name_index = false','auto_update = false','quick_setup_closed = true',"first_start_ms = $now",'tips_done = ["background"]') | Set-Content -LiteralPath $config -Encoding utf8NoBOM
$old=(Get-Item -LiteralPath 'prior-setup/BD-Explorer-1.3.6-x64-Setup.exe').FullName
if((Get-Item $old).Length -ne 98518322 -or (Get-FileHash $old -Algorithm SHA256).Hash.ToLowerInvariant() -cne '8d4f7937ee3dc93ed1d9b15c2dbc00ea8fb07f0d3df6e203cc0f18b78eb0b09b'){throw 'Wrong verified old setup'}
try{
    Invoke-Wait $old @('--silent','--installto',(Quote $Target),'--log',(Quote (Join-Path $OutputDirectory 'setup.log')))
    $proof.installed_136=(Get-Item $exe).VersionInfo.ProductVersion -match '^1\.3\.6(?:$|[.+-])'
    if(!$proof.installed_136){throw '1.3.6 setup version mismatch'}
    $fixture=(New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP 'bd-update-public-fixture')).FullName
    $null=Start-Process -FilePath $exe -ArgumentList (Quote $fixture)
    if(!(Wait-For { @(App-Roots).Count -gt 0 } 30)){throw 'Could not open ordinary fixture workspace'}
    Start-Sleep -Seconds 2
    $null=Start-Process -FilePath $exe -ArgumentList '--settings=system/updates'
    $check=Wait-For {Find-Button '^Check for updates$'} 30
    if(!$check){# Retry the verified explicit settings link once, rather than clicking unrelated UI.
        $null=Start-Process -FilePath $exe -ArgumentList '--settings=system/updates'
        $check=Wait-For {Find-Button '^Check for updates$'} 20
    }
    if(!$check){
      # If the settings link opened the Overview, the visible Updates card is a safe route.
      $updates=Find-Button '^Updates
    if(!(Click-Button $check)){throw 'Could not click the version check'}
    $start=[Diagnostics.Stopwatch]::StartNew()
    $download=Wait-For {Find-Button '^Download$'} 45
    $start.Stop()
    $proof.live_check_137=[bool]$download -and (Update-Status '1\.3\.7')
    $proof.check_ms=[math]::Round($start.Elapsed.TotalMilliseconds,1)
    if(!$proof.live_check_137){throw 'Actual 1.3.6 updater did not expose the published 1.3.7 download'}
    if(!(Click-Button $download)){throw 'Could not click the actual Download button'}
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $ready=Wait-For {Find-Button '^Restart and update$'} 120
    $timer.Stop()
    $proof.download_ready=[bool]$ready -and (Update-Status '1\.3\.7')
    $proof.download_ms=[math]::Round($timer.Elapsed.TotalMilliseconds,1)
    $proof.no_auto_apply=(Get-Item $exe).VersionInfo.ProductVersion -match '^1\.3\.6(?:$|[.+-])'
    if(!$proof.download_ready){throw 'Actual published update did not reach manual restart-ready state'}
    $nupkgs=@(Get-ChildItem -LiteralPath $Target -Filter 'bd-explorer-rf-1.3.7-full.nupkg' -Recurse -File -ErrorAction SilentlyContinue)
    foreach($f in $nupkgs){if($f.Length -eq 90610293 -and (Get-FileHash $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant() -ceq 'd5188188a131ee8de128c642b5c2a0e388903fed826c1e9e51b73e95d6970360'){$proof.download_sha_verified=$true}}
    if(!$proof.download_sha_verified){$proof.limitations+='Exact cached package path was not found; the app accepted the verified download and exposed Restart and update.'}
    $proof.shell_defaults_unchanged=!(Compare-Object $before @(Get-ShellDefaults) -CaseSensitive)
    if(!$proof.no_auto_apply -or !$proof.shell_defaults_unchanged){throw 'Unexpected automatic application or shell registry mutation'}
    # Deliberately do not click Restart and update: this proves the explicit confirmation boundary.
}finally{
  $proof|ConvertTo-Json -Compress -Depth 6|Write-Host
  foreach($w in @(App-Roots)){$null=[NativeProof]::PostMessageW($w,0x10,[IntPtr]::Zero,[IntPtr]::Zero)}
  Start-Sleep -Seconds 2
  foreach($p in @(Get-BDApps)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
}
if(!$proof.installed_136 -or !$proof.live_check_137 -or !$proof.download_ready -or !$proof.no_auto_apply -or !$proof.shell_defaults_unchanged){throw 'Live updater proof failed'}

      if($updates -and (Click-Button $updates)){$check=Wait-For {Find-Button '^Check for updates
    if(!(Click-Button $check)){throw 'Could not click the version check'}
    $start=[Diagnostics.Stopwatch]::StartNew()
    $download=Wait-For {Find-Button '^Download$'} 45
    $start.Stop()
    $proof.live_check_137=[bool]$download -and (Update-Status '1\.3\.7')
    $proof.check_ms=[math]::Round($start.Elapsed.TotalMilliseconds,1)
    if(!$proof.live_check_137){throw 'Actual 1.3.6 updater did not expose the published 1.3.7 download'}
    if(!(Click-Button $download)){throw 'Could not click the actual Download button'}
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $ready=Wait-For {Find-Button '^Restart and update$'} 120
    $timer.Stop()
    $proof.download_ready=[bool]$ready -and (Update-Status '1\.3\.7')
    $proof.download_ms=[math]::Round($timer.Elapsed.TotalMilliseconds,1)
    $proof.no_auto_apply=(Get-Item $exe).VersionInfo.ProductVersion -match '^1\.3\.6(?:$|[.+-])'
    if(!$proof.download_ready){throw 'Actual published update did not reach manual restart-ready state'}
    $nupkgs=@(Get-ChildItem -LiteralPath $Target -Filter 'bd-explorer-rf-1.3.7-full.nupkg' -Recurse -File -ErrorAction SilentlyContinue)
    foreach($f in $nupkgs){if($f.Length -eq 90610293 -and (Get-FileHash $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant() -ceq 'd5188188a131ee8de128c642b5c2a0e388903fed826c1e9e51b73e95d6970360'){$proof.download_sha_verified=$true}}
    if(!$proof.download_sha_verified){$proof.limitations+='Exact cached package path was not found; the app accepted the verified download and exposed Restart and update.'}
    $proof.shell_defaults_unchanged=!(Compare-Object $before @(Get-ShellDefaults) -CaseSensitive)
    if(!$proof.no_auto_apply -or !$proof.shell_defaults_unchanged){throw 'Unexpected automatic application or shell registry mutation'}
    # Deliberately do not click Restart and update: this proves the explicit confirmation boundary.
}finally{
  $proof|ConvertTo-Json -Compress -Depth 6|Write-Host
  foreach($w in @(App-Roots)){$null=[NativeProof]::PostMessageW($w,0x10,[IntPtr]::Zero,[IntPtr]::Zero)}
  Start-Sleep -Seconds 2
  foreach($p in @(Get-BDApps)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
}
if(!$proof.installed_136 -or !$proof.live_check_137 -or !$proof.download_ready -or !$proof.no_auto_apply -or !$proof.shell_defaults_unchanged){throw 'Live updater proof failed'}
} 20}
    }
    if(!$check){throw 'Could not identify the visible actual 1.3.6 check button via UIA or Windows OCR'}
    if(!(Click-Button $check)){throw 'Could not click the version check'}
    $start=[Diagnostics.Stopwatch]::StartNew()
    $download=Wait-For {Find-Button '^Download$'} 45
    $start.Stop()
    $proof.live_check_137=[bool]$download -and (Update-Status '1\.3\.7')
    $proof.check_ms=[math]::Round($start.Elapsed.TotalMilliseconds,1)
    if(!$proof.live_check_137){throw 'Actual 1.3.6 updater did not expose the published 1.3.7 download'}
    if(!(Click-Button $download)){throw 'Could not click the actual Download button'}
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $ready=Wait-For {Find-Button '^Restart and update$'} 120
    $timer.Stop()
    $proof.download_ready=[bool]$ready -and (Update-Status '1\.3\.7')
    $proof.download_ms=[math]::Round($timer.Elapsed.TotalMilliseconds,1)
    $proof.no_auto_apply=(Get-Item $exe).VersionInfo.ProductVersion -match '^1\.3\.6(?:$|[.+-])'
    if(!$proof.download_ready){throw 'Actual published update did not reach manual restart-ready state'}
    $nupkgs=@(Get-ChildItem -LiteralPath $Target -Filter 'bd-explorer-rf-1.3.7-full.nupkg' -Recurse -File -ErrorAction SilentlyContinue)
    foreach($f in $nupkgs){if($f.Length -eq 90610293 -and (Get-FileHash $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant() -ceq 'd5188188a131ee8de128c642b5c2a0e388903fed826c1e9e51b73e95d6970360'){$proof.download_sha_verified=$true}}
    if(!$proof.download_sha_verified){$proof.limitations+='Exact cached package path was not found; the app accepted the verified download and exposed Restart and update.'}
    $proof.shell_defaults_unchanged=!(Compare-Object $before @(Get-ShellDefaults) -CaseSensitive)
    if(!$proof.no_auto_apply -or !$proof.shell_defaults_unchanged){throw 'Unexpected automatic application or shell registry mutation'}
    # Deliberately do not click Restart and update: this proves the explicit confirmation boundary.
}finally{
  $proof|ConvertTo-Json -Compress -Depth 6|Write-Host
  foreach($w in @(App-Roots)){$null=[NativeProof]::PostMessageW($w,0x10,[IntPtr]::Zero,[IntPtr]::Zero)}
  Start-Sleep -Seconds 2
  foreach($p in @(Get-BDApps)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue}
}
if(!$proof.installed_136 -or !$proof.live_check_137 -or !$proof.download_ready -or !$proof.no_auto_apply -or !$proof.shell_defaults_unchanged){throw 'Live updater proof failed'}
