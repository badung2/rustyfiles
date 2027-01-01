# Exact shipped executable graphics diagnosis, disposable CI runner only.
param([Parameter(Mandatory=$true)][string]$Setup,[Parameter(Mandatory=$true)][string]$OutputDirectory)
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
$proof=[ordered]@{}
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
$target=Join-Path $env:LOCALAPPDATA 'bd-explorer-rf'
$profileDir=Join-Path $env:APPDATA 'bd-explorer-rf'
$fixture=(New-Item -ItemType Directory -Path (Join-Path $env:TEMP 'bd-rf-native-contrast-fixture')).FullName
if((Test-Path -LiteralPath $target) -or (Test-Path -LiteralPath $profileDir)){throw 'Expected disposable clean runner'}
$null=New-Item -ItemType Directory -Path $profileDir
$now=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
@('theme = "light"','language = "en"','run_in_background = false','hide_tray_icon = true','catch_explorer_windows = false','name_index = false','auto_update = false','quick_setup_closed = true',"first_start_ms = $now",'tips_done = ["background"]') | Set-Content (Join-Path $profileDir 'settings.toml') -Encoding UTF8
if((Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash -ne '8d4f7937ee3dc93ed1d9b15c2dbc00ea8fb07f0d3df6e203cc0f18b78eb0b09b'){throw 'Wrong setup hash'}
$env:RUST_LOG='info'
$installer=Start-Process -FilePath $Setup -ArgumentList @('--silent','--installto',('"'+$target+'"')) -PassThru
if(!$installer.WaitForExit(180000) -or $installer.ExitCode){throw 'Installer failed'}
$exe=Join-Path $target 'current\bd-explorer-rf.exe'
$argus=Join-Path $target 'current\argus\Argus.exe'
if((Get-FileHash $argus -Algorithm SHA256).Hash -ne 'de93af6da2e665658802e30a5440fbed728749e2967a7cab343a5ddc222990c5'){throw 'Wrong embedded Argus hash'}
$ref=$null;$form=$null;$main=$null;$child=[IntPtr]::Zero;$oldParent=[IntPtr]::Zero
try{
    # Top-level embedded-mode reference: same guest bytes, same private prefs, no --hidden.
    $configRoot=(New-Item -ItemType Directory -Path (Join-Path $env:TEMP 'bd-rf-native-argus-reference')).FullName
    $ident='dev.argus.taskmanager.bd-explorer.native-proof'
    $roam=(New-Item -ItemType Directory -Path (Join-Path $configRoot 'roaming')).FullName
    $local=(New-Item -ItemType Directory -Path (Join-Path $configRoot 'local')).FullName
    $prefs=(New-Item -ItemType Directory -Path (Join-Path $roam $ident)).FullName
    '{"onboarding":999,"seenVersion":"0.10.1","closeToTray":false,"trayVisible":false,"trayCard":false,"hotkeyEnabled":false,"updateCheck":false,"updateNotify":false}' | Set-Content (Join-Path $prefs 'settings.json') -Encoding ASCII
    $oldRoam=$env:APPDATA;$oldLocal=$env:LOCALAPPDATA
    try{
        $env:APPDATA=$roam;$env:LOCALAPPDATA=$local
        $ref=Start-Process -FilePath $argus -ArgumentList @('--identifier',$ident,'--opaque-window','--bd-explorer-embedded') -PassThru
    }finally{$env:APPDATA=$oldRoam;$env:LOCALAPPDATA=$oldLocal}
    $refhwnd=Wait-Window $ref.Id
    $null=[NativeProof]::SetForegroundWindow($refhwnd)
    Start-Sleep -Seconds 4
    $proof.standalone=Capture-Pixels $refhwnd 'standalone-top-level'
    Stop-Process -Id $ref.Id -Force;$null=$ref.WaitForExit(10000);$ref=$null
    # Actual BD Explorer user path (sidebar), with exact same installed executable.
    $null=Start-Process -FilePath $exe -ArgumentList ('"'+$fixture+'"')
    for($i=0;$i -lt 40;$i++){
        $main=@(Get-Process -Name bd-explorer-rf -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq $exe -and $_.MainWindowHandle -ne [IntPtr]::Zero} | Select-Object -First 1)
        if($main.Count){break};Start-Sleep -Milliseconds 300
    }
    if(!$main.Count){throw 'BD Explorer window unavailable'}
    $main=$main[0];$hwnd=$main.MainWindowHandle
    $null=[NativeProof]::SetForegroundWindow($hwnd);Start-Sleep -Milliseconds 400
    $a=[System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
    $cond=New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty,'Task Manager')
    $e=$a.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$cond)
    if(!$e -or [NativeProof]::GetForegroundWindow() -ne $hwnd){throw 'Task Manager sidebar inaccessible; no mouse sent'}
    $b=$e.Current.BoundingRectangle
    $null=[NativeProof]::SetCursorPos([int]($b.X+$b.Width/2),[int]($b.Y+$b.Height/2))
    [NativeProof]::mouse_event(2,0,0,0,[UIntPtr]::Zero);[NativeProof]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
    for($i=0;$i -lt 70;$i++){
        $guests=@(Get-Process -Name Argus -ErrorAction SilentlyContinue | Where-Object {$_.Path -match '\\bd-explorer-argus-[0-9a-f]+\\Argus.exe$'})
        if($guests.Count -eq 1){$child=Largest-Window $guests[0].Id $hwnd;if($child -ne [IntPtr]::Zero){break}}
        Start-Sleep -Milliseconds 300
    }
    if($child -eq [IntPtr]::Zero){throw 'No actual embedded child'}
    Start-Sleep -Seconds 4
    $proof.embedded=Capture-Pixels $child 'actual-embedded-guest'
    $oldParent=[NativeProof]::GetParent($child)
    if($oldParent -eq [IntPtr]::Zero){throw 'No actual embedded panel parent'}
    $r=New-Object NativeProof+Rect
    $null=[NativeProof]::GetWindowRect($child,[ref]$r)
    $w=$r.Right-$r.Left;$h=$r.Bottom-$r.Top
    # Reparent the SAME guest to a plain, opaque, non-GPUI Form at THE SAME screen bounds.
    # This is reversible, confined to the disposable proof environment.
    $form=New-Object System.Windows.Forms.Form
    $form.FormBorderStyle=[System.Windows.Forms.FormBorderStyle]::None
    $form.StartPosition=[System.Windows.Forms.FormStartPosition]::Manual
    $form.Location=New-Object Drawing.Point($r.Left,$r.Top)
    $form.Size=New-Object Drawing.Size($w,$h)
    $form.BackColor=[Drawing.Color]::White
    $form.TopMost=$true
    $form.Show();[System.Windows.Forms.Application]::DoEvents()
    $null=[NativeProof]::SetParent($child,$form.Handle)
    if([NativeProof]::GetParent($child) -ne $form.Handle){throw 'Native reparent failed; restoring original ownership'}
    $null=[NativeProof]::SetWindowPos($child,[IntPtr]::Zero,0,0,$w,$h,0x34)
    $null=[NativeProof]::ShowWindowAsync($child,4)
    for($i=0;$i -lt 20;$i++){[System.Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 150}
    $proof.same_guest_native_container=Capture-Pixels $child 'same-guest-native-container'
    $proof.same_guest_pid_unchanged=[NativeProof]::Pid($child) -eq $guests[0].Id
    $null=[NativeProof]::SetParent($child,$oldParent)
    if([NativeProof]::GetParent($child) -ne $oldParent){throw 'Failed to restore exact original guest parent'}
    $null=[NativeProof]::SetWindowPos($child,[IntPtr]::Zero,0,0,$w,$h,0x34)
    $form.Hide();$form.Close();$form.Dispose();$form=$null
    $null=[NativeProof]::SetForegroundWindow($hwnd)
    Start-Sleep -Seconds 2
    $proof.restored=Capture-Pixels $child 'same-guest-restored'
}catch{$proof.failure=$_.Exception.Message}
finally{
    if($child -ne [IntPtr]::Zero -and $oldParent -ne [IntPtr]::Zero -and [NativeProof]::GetParent($child) -ne $oldParent){$null=[NativeProof]::SetParent($child,$oldParent)}
    if($form){$form.Hide();$form.Close();$form.Dispose()}
    if($ref -and !$ref.HasExited){Stop-Process -Id $ref.Id -Force}
    foreach($own in @(Get-Process -Name bd-explorer-rf -ErrorAction SilentlyContinue | Where-Object Path -eq $exe)){
        $null=$own.CloseMainWindow();if(!$own.WaitForExit(5000)){Stop-Process -Id $own.Id -Force}
    }
    $proof | ConvertTo-Json -Depth 15 | Set-Content (Join-Path $OutputDirectory 'native-contrast-proof.json') -Encoding UTF8
    Write-Host ($proof | ConvertTo-Json -Depth 15 -Compress)
}
