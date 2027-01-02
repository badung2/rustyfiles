param([Parameter(Mandatory=$true)][string]$OutputDirectory,[Parameter(Mandatory=$true)][string]$ArtifactDirectory,[Parameter(Mandatory=$true)][string]$OracleDirectory)
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or !$env:RUNNER_TEMP){throw 'Requires disposable GitHub Windows runner'}
$ErrorActionPreference='Stop'
$root=Join-Path $env:RUNNER_TEMP ('bd-new-ui-'+[guid]::NewGuid().ToString('N'))
$evidence=[IO.Path]::GetFullPath($OutputDirectory)
$profile=Join-Path $root 'profile'
$downloads=(Resolve-Path -LiteralPath $ArtifactDirectory).Path
$oracle=(Resolve-Path -LiteralPath $OracleDirectory).Path
$stockOracle=Get-Content -LiteralPath (Join-Path $oracle 'stock-oracle.json') -Raw|ConvertFrom-Json
$proof=[ordered]@{pass=$false;source='bb59fae13e972be5886e299f41d4235c340b42ca';checks=[ordered]@{};menu=[ordered]@{};error=$null}
$app=$null;$server=$null
function Check([string]$Name,[bool]$Ok){$proof.checks[$Name]=$Ok;if(!$Ok){throw "Failed: $Name"}}
function Stage([string]$Name){Write-Host ('QA '+$Name+' '+[DateTime]::Now.ToString('HH:mm:ss'))}
function Wait-Value([scriptblock]$Get,[int]$Seconds=20){
 $until=[DateTime]::UtcNow.AddSeconds($Seconds)
 do {$v=& $Get;if($v){return $v};Start-Sleep -Milliseconds 100}while([DateTime]::UtcNow -lt $until)
 return $null
}
Add-Type -AssemblyName System.Windows.Forms,System.Drawing,UIAutomationClient,UIAutomationTypes,System.IO.Compression.FileSystem
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class Bd1312 {
 public delegate bool EnumFn(IntPtr hwnd,IntPtr arg);
 [StructLayout(LayoutKind.Sequential)] public struct Rect {public int Left,Top,Right,Bottom;}
 [DllImport("user32.dll")] static extern bool EnumWindows(EnumFn cb,IntPtr arg);
 [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
 [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
 [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr hwnd,int attr,out int val,int size);
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd,out Rect r);
 [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd,int cmd);
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
 [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
 [DllImport("user32.dll")] public static extern void mouse_event(uint f,uint x,uint y,uint data,UIntPtr extra);
 [DllImport("user32.dll")] public static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
 public static uint Pid(IntPtr hwnd){uint p;GetWindowThreadProcessId(hwnd,out p);return p;}
 public static IntPtr[] Windows(uint pid){var v=new List<IntPtr>(); EnumWindows((h,p)=>{int hidden=0;DwmGetWindowAttribute(h,14,out hidden,4);if(Pid(h)==pid && IsWindowVisible(h) && hidden==0)v.Add(h);return true;},IntPtr.Zero);return v.ToArray();}
}
'@
$null=[Bd1312]::SetThreadDpiAwarenessContext([IntPtr](-4))
function MainHwnd {
 if(!$app){return [IntPtr]::Zero}
 $app.Refresh()
 if($app.HasExited){return [IntPtr]::Zero}
 # Popup windows can become Process.MainWindowHandle while they own focus. Keep the actual workspace.
 $wins=@(foreach($h in [Bd1312]::Windows($app.Id)){
    $r=New-Object Bd1312+Rect
    if([Bd1312]::GetWindowRect($h,[ref]$r)){
     $w=$r.Right-$r.Left;$ht=$r.Bottom-$r.Top
     if($w -ge 500 -and $ht -ge 400){[pscustomobject]@{h=$h;area=$w*$ht}}
    }
 })
 if(!$wins.Count){return [IntPtr]::Zero}
 return @($wins|Sort-Object {$_.area} -Descending|Select-Object -First 1)[0].h
}
function Focus-Main {
 $h=MainHwnd
 if($h -eq [IntPtr]::Zero){throw 'No candidate window'}
 $null=[Bd1312]::SetForegroundWindow($h)
 Start-Sleep -Milliseconds 150
 Check 'candidate_owns_focus' ([Bd1312]::Pid([Bd1312]::GetForegroundWindow()) -eq $app.Id)
}
function UiRows([IntPtr]$Hwnd){
 try{ $a=[System.Windows.Automation.AutomationElement]::FromHandle($Hwnd);return $a.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition) }catch{return @()}
}
function Find-Row([string]$Pattern,[int]$MinX=-1,[int]$MaxX=99999,[string]$Type='', [IntPtr]$Only=[IntPtr]::Zero){
 if(!$app){return $null}
 $wins=if($Only -ne [IntPtr]::Zero){@($Only)}else{@(MainHwnd)+@([Bd1312]::Windows($app.Id))}
 foreach($w in $wins|Select-Object -Unique){
 if(!$w){continue};foreach($el in (UiRows $w)){
 try{$b=$el.Current.BoundingRectangle;$x=$b.Left+$b.Width/2;if(!$el.Current.IsOffscreen -and !$b.IsEmpty -and $x -ge $MinX -and $x -le $MaxX -and $el.Current.Name -match $Pattern -and (!$Type -or $el.Current.ControlType.ProgrammaticName -eq $Type)){return $el}}catch{}
 }}
 return $null
}
function Click-At([int]$X,[int]$Y,[bool]$Right=$false){
 if([Bd1312]::Pid([Bd1312]::GetForegroundWindow()) -ne $app.Id){throw 'Candidate no longer owns foreground; no input sent'}
 $null=[Bd1312]::SetCursorPos($X,$Y)
 if($Right){[Bd1312]::mouse_event(8,0,0,0,[UIntPtr]::Zero);[Bd1312]::mouse_event(16,0,0,0,[UIntPtr]::Zero)}
 else{[Bd1312]::mouse_event(2,0,0,0,[UIntPtr]::Zero);[Bd1312]::mouse_event(4,0,0,0,[UIntPtr]::Zero)}
}
function Click-Row($El){if(!$El){throw 'Missing UI row'};$b=$El.Current.BoundingRectangle;Click-At ([int]($b.Left+$b.Width/2)) ([int]($b.Top+$b.Height/2))}
function Key([byte]$Key,[byte]$Modifier=0){
 if([Bd1312]::Pid([Bd1312]::GetForegroundWindow()) -ne $app.Id){throw 'Candidate no longer owns foreground'}
 if($Modifier){[Bd1312]::keybd_event($Modifier,0,0,[UIntPtr]::Zero)}
 [Bd1312]::keybd_event($Key,0,0,[UIntPtr]::Zero);[Bd1312]::keybd_event($Key,0,2,[UIntPtr]::Zero)
 if($Modifier){[Bd1312]::keybd_event($Modifier,0,2,[UIntPtr]::Zero)}
}
function Box([IntPtr]$H){
 $r=New-Object Bd1312+Rect
 if(![Bd1312]::GetWindowRect($H,[ref]$r)){throw 'Bad hwnd'}
 return @($r.Left,$r.Top,$r.Right,$r.Bottom)
}
function Shot([string]$Name,$Bounds){
 if([Bd1312]::Pid([Bd1312]::GetForegroundWindow()) -ne $app.Id){throw 'Foreground changed before capture'}
 $work=[System.Windows.Forms.Screen]::FromPoint([Drawing.Point]::new([int]($Bounds[0]+20),[int]($Bounds[1]+30))).Bounds
 $x=[math]::Max($Bounds[0],$work.Left);$y=[math]::Max($Bounds[1],$work.Top)
 $w=[math]::Min($Bounds[2],$work.Right)-$x;$h=[math]::Min($Bounds[3],$work.Bottom)-$y
 if($w -lt 10 -or $h -lt 10){throw 'Capture bounds too small'}
 $bmp=[Drawing.Bitmap]::new([int]$w,[int]$h);try{$g=[Drawing.Graphics]::FromImage($bmp);try{$g.CopyFromScreen([int]$x,[int]$y,0,0,$bmp.Size)}finally{$g.Dispose()};$bmp.Save((Join-Path $evidence "$Name.png"),[Drawing.Imaging.ImageFormat]::Png)}finally{$bmp.Dispose()}
}
function Snapshot-UI([string]$Name){
 $main=MainHwnd;$mb=Box $main
 $rows=@(foreach($el in (UiRows $main)){try{$b=$el.Current.BoundingRectangle;if(!$el.Current.IsOffscreen -and $el.Current.Name){[pscustomobject]@{name=$el.Current.Name;type=$el.Current.ControlType.ProgrammaticName;box=@($b.Left,$b.Top,$b.Width,$b.Height)}}}catch{}})
 $rows|ConvertTo-Json -Depth 5|Set-Content (Join-Path $evidence "$Name.json") -Encoding UTF8
 Shot $Name @(($mb[0]+3),($mb[1]+4),($mb[2]-3),($mb[3]-3))
}
function Popups{
 $main=MainHwnd
 foreach($h in ([Bd1312]::Windows($app.Id))){
 if($h -eq $main){continue}
 $b=Box $h
 if(($b[2]-$b[0]) -ge 70 -and ($b[3]-$b[1]) -ge 55 -and ($b[2]-$b[0]) -lt 750){[pscustomobject]@{hwnd=$h;box=$b}}
 }
}
function Sidebar-Row([string]$Pattern,[int]$Seconds=12){
 $until=[DateTime]::UtcNow.AddSeconds($Seconds)
 do{
  $side=Find-Row '^Sidebar$'
  if(!$side){Start-Sleep -Milliseconds 150;continue}
  $view=$side.Current.BoundingRectangle
  $el=Find-Row $Pattern -MaxX ([int]$view.Right)
  if($el){$r=$el.Current.BoundingRectangle;if($r.Top -ge $view.Top -and $r.Bottom -le $view.Bottom){return $el}}
  if([Bd1312]::Pid([Bd1312]::GetForegroundWindow()) -ne $app.Id){throw 'Candidate lost focus before sidebar scroll'}
  $null=[Bd1312]::SetCursorPos([int]($view.Left+[math]::Min(100,$view.Width/2)),[int]($view.Top+$view.Height/2))
  $direction=if($el -and $el.Current.BoundingRectangle.Top -lt $view.Top){[int]360}else{[int](-360)}
  $wheel=[BitConverter]::ToUInt32([BitConverter]::GetBytes($direction),0)
  [Bd1312]::mouse_event(0x0800,0,0,$wheel,[UIntPtr]::Zero)
  Start-Sleep -Milliseconds 200
 }while([DateTime]::UtcNow -lt $until)
 return $null
}
function Click-SafeRow($El){
 if(!$El){throw 'Missing UI row'}
 if($El.Current.ProcessId -ne $app.Id){throw 'Wrong UIA owner'}
 $b=$El.Current.BoundingRectangle;$side=Find-Row '^Sidebar$'
 if($side -and $b.Left -lt $side.Current.BoundingRectangle.Right -and $b.Right -le ($side.Current.BoundingRectangle.Right+4)){
  $El=Sidebar-Row ('^'+[regex]::Escape($El.Current.Name)+'$')
  if(!$El){throw 'Sidebar row could not be brought into the visible viewport'}
 }
 Click-Row $El
}
function Ocr-Rows([IntPtr]$H,[string]$Name){
 $box=Box $H
 Shot $Name $box
 $path=Join-Path $evidence "$Name.png"
 $raw=& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $ocrScript -Image $path
 if($LASTEXITCODE){throw 'Windows OCR helper failed'}
 $v=@($raw|ConvertFrom-Json)
 $v | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $evidence "$Name-ocr.json") -Encoding utf8
 return @{lines=$v;box=$box}
}
function Ocr-Label([IntPtr]$H,[string]$Label,[string]$Name,[bool]$Right=$true,[int]$Seconds=20){
 $wanted=($Label -replace '\s+','')
 $wordsWanted=$Label -split '\s+'
 $deadline=[DateTime]::UtcNow.AddSeconds($Seconds)
 do{
  $image=Ocr-Rows $H $Name
  $candidates=@(foreach($line in $image.lines){
   $words=@($line.words)
   for($i=0;$i -lt $words.Count;$i++){
    for($count=[Math]::Max(1,$wordsWanted.Count-1);$count -le [Math]::Min($wordsWanted.Count+2,$words.Count-$i);$count++){
     $group=@($words[$i..($i+$count-1)])
     if((($group.text -join '') -replace '\s+','') -ieq $wanted){
       $first=$group[0];$last=$group[-1]
       $x=$image.box[0]+($first.x+$last.x+$last.w)/2
       $y=$image.box[1]+$first.y+$first.h/2
       if(!$Right -or $x -gt $leftEnd){[pscustomobject]@{x=[int]$x;y=[int]$y}}
     }
    }
   }
  })
  if($candidates.Count){return @($candidates|Sort-Object {$_.x} -Descending|Select-Object -First 1)[0]}
  if($Right){
   if([Bd1312]::Pid([Bd1312]::GetForegroundWindow()) -ne $app.Id){throw 'Candidate lost focus before store scroll'}
   $r=Box (MainHwnd);$x=[int]($r[2]-100);$y=[int]($r[1]+0.75*($r[3]-$r[1]))
   $null=[Bd1312]::SetCursorPos($x,$y)
   $wheel=[BitConverter]::ToUInt32([BitConverter]::GetBytes([int](-240)),0)
   [Bd1312]::mouse_event(0x0800,0,0,$wheel,[UIntPtr]::Zero)
  }
  Start-Sleep -Milliseconds 400
 }while([DateTime]::UtcNow -lt $deadline)
 throw "OCR did not see $Label"
}
function Click-Catalog([string]$Label,[string]$Name,[int]$Seconds=20){
 $ui=Find-Row ('^'+[regex]::Escape($Label)+'$') -MinX $leftEnd
 if($ui){Click-SafeRow $ui;return}
 $row=Ocr-Label (MainHwnd) $Label $Name $true $Seconds
 Click-At $row.x $row.y
}
function Measure-New([string]$Name,[bool]$Create=$false){
 Focus-Main
 $r=Find-Row '^New$|^New item$|^Create new$'
 if(!$r){$r=Find-Row '^New\b(?! tab)' }
 Check "$Name-new-button" ([bool]$r)
 $sw=[Diagnostics.Stopwatch]::StartNew();Click-Row $r
 $menu=Wait-Value { $p=@(Popups); if($p.Count){@($p|Sort-Object {($_.box[2]-$_.box[0])*($_.box[3]-$_.box[1])} -Descending|Select-Object -First 1)[0]} } 8
 Check "$Name-menu-visible" ([bool]$menu)
 $first=$sw.ElapsedMilliseconds
 $marks=@()
 for($i=0;$i -lt 8;$i++){ $m=@(Popups|Where-Object hwnd -eq $menu.hwnd)[0];if($m){$marks+=($m.box -join ',')};Start-Sleep -Milliseconds 90 }
 $proof.menu[$Name]=[ordered]@{first_visible_ms=$first;box=$menu.box;geometry_samples=$marks}
 Check "$Name-stable" ($marks.Count -ge 4 -and @($marks|Select-Object -Unique).Count -eq 1)
 Shot "$Name-menu" $menu.box
 if($Create){
  $folder=Find-Row '^Folder$|^Folder\s+Ctrl' -Only $menu.hwnd
  if($folder){Click-Row $folder}else{$p=Ocr-Label $menu.hwnd 'Folder' "$Name-folder" $false 10;Click-At $p.x $p.y}
  Start-Sleep -Milliseconds 300
  Key 13
  Check "$Name-created" ([bool](Wait-Value { Get-ChildItem -LiteralPath $data -Directory|Where-Object Name -ne 'original-folder'|Select-Object -First 1 } 6))
 }else{Key 27}
 Start-Sleep -Milliseconds 350
}
try{
 Stage 'package'
 $null=New-Item -ItemType Directory -Force $evidence,$profile,$downloads,(Join-Path $root 'serve')
 if(!(Test-Path (Join-Path $downloads 'build-proof.json'))){throw 'Artifact build proof missing'}
 $m=Get-Content (Join-Path $downloads 'build-proof.json') -Raw|ConvertFrom-Json
 Check 'candidate_identity' ($m.source_commit -eq $proof.source -and $m.version -eq '1.3.12')
 $pkg=Join-Path $downloads $m.full_package;$setup=Join-Path $downloads $m.setup
 Check 'package_sha' ((Get-FileHash $pkg -Algorithm SHA256).Hash -ieq $m.full_package_sha256)
 Check 'setup_sha' ((Get-FileHash $setup -Algorithm SHA256).Hash -ieq $m.setup_sha256)
 $proof.package=[ordered]@{name=$m.full_package;sha256=$m.full_package_sha256;bytes=(Get-Item $pkg).Length;setup_sha256=$m.setup_sha256;setup_bytes=(Get-Item $setup).Length}
 $unpacked=Join-Path $root 'unpacked'
 if(Test-Path $unpacked){throw 'Expected fresh scratch extraction'}
 [IO.Compression.ZipFile]::ExtractToDirectory($pkg,$unpacked)
 $exe=Join-Path $unpacked 'lib\app\bd-explorer-rf.exe'
 $expected=@($m.files|Where-Object name -eq 'bd-explorer-rf.exe')[0]
 Check 'exact_app_binary' ((Get-FileHash $exe -Algorithm SHA256).Hash -ieq $expected.sha256)
 Stage 'isolated fixtures'
 $ocrScript=Join-Path $root 'ocr.ps1'
@'
param([string]$Image)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null=[Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
$null=[Windows.Storage.Streams.IRandomAccessStream,Windows.Storage.Streams,ContentType=WindowsRuntime]
$null=[Windows.Storage.FileAccessMode,Windows.Storage,ContentType=WindowsRuntime]
$null=[Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$null=[Windows.Graphics.Imaging.SoftwareBitmap,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$null=[Windows.Graphics.Imaging.BitmapPixelFormat,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$null=[Windows.Graphics.Imaging.BitmapAlphaMode,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$null=[Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime]
$null=[Windows.Media.Ocr.OcrResult,Windows.Foundation,ContentType=WindowsRuntime]
$null=[Windows.Globalization.Language,Windows.Foundation,ContentType=WindowsRuntime]
$asTask=[System.WindowsRuntimeSystemExtensions].GetMethods()|Where-Object {
 $_.Name -eq 'AsTask' -and $_.IsGenericMethodDefinition -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq ('IAsyncOperation' + [char]96 + '1')
}|Select-Object -First 1
if(!$asTask){throw 'WinRT async adapter unavailable'}
function Await($Operation,[Type]$Type){
  $task=$asTask.MakeGenericMethod($Type).Invoke($null,@($Operation))
  $task.GetAwaiter().GetResult()
}
$file=Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($Image)) ([Windows.Storage.StorageFile])
$stream=Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
try{
  $decoder=Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
  $bitmap=Await ($decoder.GetSoftwareBitmapAsync([Windows.Graphics.Imaging.BitmapPixelFormat]::Bgra8,[Windows.Graphics.Imaging.BitmapAlphaMode]::Premultiplied)) ([Windows.Graphics.Imaging.SoftwareBitmap])
  try{
    $lang=[Windows.Globalization.Language]::new('en-US')
    $engine=[Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($lang)
    if(!$engine){$engine=[Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()}
    if(!$engine){throw 'Windows OCR engine unavailable'}
    $result=Await ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
    $lines=@(foreach($line in $result.Lines){
      [ordered]@{text=$line.Text;words=@(foreach($word in $line.Words){$b=$word.BoundingRect;[ordered]@{text=$word.Text;x=$b.X;y=$b.Y;w=$b.Width;h=$b.Height}})}
    })
    ConvertTo-Json -InputObject $lines -Depth 6 -Compress
  }finally{$bitmap.Dispose()}
}finally{$stream.Dispose()}
'@|Set-Content -LiteralPath $ocrScript -Encoding utf8

 $data=Join-Path $root 'data';$null=New-Item -ItemType Directory -Path (Join-Path $data 'original-folder\child') -Force
 'marker'|Set-Content (Join-Path $data 'test.txt')
 $csc=Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
 if(!(Test-Path $csc)){throw 'C# test fixture compiler unavailable'}
 $code=@'
using System;
using System.IO;
class Fixture {
 [STAThread] static void Main(string[] args) {
  File.WriteAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"started.txt"),string.Join("|",args));
 }
}
'@
 $cs=Join-Path $root 'marker.cs';$code|Set-Content $cs -Encoding UTF8
 $rdc=Join-Path $profile 'addons\rusty-rdc\0.0.1';$null=New-Item -ItemType Directory -Path $rdc
 & $csc /nologo /target:winexe "/out:$rdc\rusty-rdc.exe" $cs
 if($LASTEXITCODE){throw 'Fixture compile failed'}
 '{"version":"0.0.1","exe":"rusty-rdc.exe"}'|Set-Content (Join-Path (Split-Path $rdc) 'installed.json') -Encoding ascii
 $bad=Join-Path $profile 'addons\missing-addon';$null=New-Item -ItemType Directory -Path $bad; '{"version":"1.0.0","exe":"missing.exe"}'|Set-Content (Join-Path $bad 'installed.json') -Encoding ascii
 $notes=Join-Path $root 'serve\rustynotes.exe';Copy-Item "$rdc\rusty-rdc.exe" $notes
 $zip=Join-Path $root 'serve\notes.zip';Compress-Archive -LiteralPath $notes -DestinationPath $zip
 $zsha=(Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant();$zsize=(Get-Item $zip).Length
 $listen=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0);$listen.Start();$port=$listen.LocalEndpoint.Port;$listen.Stop()
 $python=(Get-Command python.exe -ErrorAction Stop).Source
 $server=Start-Process -FilePath $python -ArgumentList @('-m','http.server',"$port",'--bind','127.0.0.1','--directory',(Join-Path $root 'serve')) -PassThru -WindowStyle Hidden
 $url="http://127.0.0.1:$port/notes.zip"
 Check 'loopback_fixture_server' ([bool](Wait-Value {try { (Invoke-WebRequest "http://127.0.0.1:$port/" -TimeoutSec 2 -UseBasicParsing).StatusCode -eq 200 }catch{$false}} 8))
 @{addons=@(@{id='rustynotes';name='RustyNotes';version='0.0.1';license='MIT';source='';summary='Isolated benign UI test';files=@{x64=@{url=$url;sha256=$zsha;size=$zsize}}})}|ConvertTo-Json -Depth 10|Set-Content (Join-Path $root 'addons.json') -Encoding ascii
 '{"themes":[]}'|Set-Content (Join-Path $root 'themes.json') -Encoding ascii
 @('theme = "dark"','language = "en"','default_view = "details"','restore_session = false','run_in_background = false','hide_tray_icon = true','catch_explorer_windows = false','name_index = false','sidebar_tree = false','sidebar_tree_offered = true','windows_file_explorer_theme = true','auto_update = false','quick_setup_closed = true','tips_done = ["background"]','star_asked = true','donate_never = true')|Set-Content (Join-Path $profile 'settings.toml') -Encoding ascii
 $env:BD_EXPLORER_RF_CONFIG_DIR=$profile
 $env:RUSTYFILES_MULTI_INSTANCE='1'
 $env:RUSTYFILES_ADDONS_MANIFEST=(Join-Path $root 'addons.json')
 $env:RUSTYFILES_THEMES_MANIFEST=(Join-Path $root 'themes.json')
 $env:RUSTYFILES_INDEX_ROOTS=$data
 Stage 'candidate launch'
 $app=Start-Process -FilePath $exe -ArgumentList @($data) -PassThru
 Check 'candidate_started' ([bool](Wait-Value {$h=MainHwnd;if($h -ne [IntPtr]::Zero){$h}} 40))
 $main=MainHwnd
 $null=[Bd1312]::ShowWindow($main,3)
 Focus-Main
 Check 'store_row' ([bool](Sidebar-Row '^Add-on store$' 15))
 $b=Box (MainHwnd);$sidebar=Find-Row '^Sidebar$';$leftEnd=if($sidebar){$r=$sidebar.Current.BoundingRectangle;[int]($r.Left+$r.Width)}else{$b[0]+340}
 Check 'existing_rdc_visible' ([bool](Sidebar-Row '^RUSTY-RDC$' 12))
 Check 'no_dead_or_uninstalled_row' (!(Find-Row '^missing-addon$' -MaxX $leftEnd) -and !(Find-Row '^RustyNotes$' -MaxX $leftEnd))
 Snapshot-UI 'sidebar-initial'
 Click-SafeRow (Find-Row '^RUSTY-RDC$' -MaxX $leftEnd)
 Check 'rdc_clicked_real_fixture' ([bool](Wait-Value {Test-Path (Join-Path $rdc 'started.txt')} 8))
 Check 'shared_launch_args' ((Get-Content (Join-Path $rdc 'started.txt') -Raw) -match '--theme\|dark\|--lang\|en')
 Stage 'New menu cold and warm'
 try{Measure-New 'cold';Measure-New 'warm' $true}catch{$proof['new_error']=$_.ToString();$proof['new_stack']=$_.ScriptStackTrace;try{Key 27}catch{};try{Snapshot-UI 'new-failure'}catch{}}
 Stage 'store install and remove'
 Focus-Main
 Click-SafeRow (Find-Row '^Add-on store$')
 Check 'store_opens_catalog' ([bool](Wait-Value {Find-Row '^Search add-ons$'} 25))
 Snapshot-UI 'store-open'
 $null=Ocr-Label (MainHwnd) 'RustyNotes' 'store-catalog' $true 30
 Click-Catalog 'Install' 'store-install-button' 15
 $now=Join-Path $profile 'addons\rustynotes\0.0.1'
 Check 'fixture_installed' ([bool](Wait-Value {Test-Path (Join-Path $now 'rustynotes.exe')} 30))
 Check 'installed_sidebar_update' ([bool](Sidebar-Row '^RustyNotes$' 15))
 Snapshot-UI 'sidebar-installed'
 Click-SafeRow (Find-Row '^RustyNotes$' -MaxX $leftEnd)
 Check 'notes_clicked_real_fixture' ([bool](Wait-Value {Test-Path (Join-Path $now 'started.txt')} 8))
 Check 'notes_shared_launch_args' ((Get-Content (Join-Path $now 'started.txt') -Raw) -match '--theme\|dark\|--lang\|en')
 Click-SafeRow (Find-Row '^Add-on store$')
 Check 'store_still_open' ([bool](Wait-Value {Find-Row '^Search add-ons$'} 10))
 Click-Catalog 'RustyNotes' 'store-installed-card' 15
 Click-Catalog 'Remove' 'store-remove-button' 15
 Check 'fixture_removed' ([bool](Wait-Value {!(Test-Path (Join-Path $profile 'addons\rustynotes\installed.json'))} 15))
 Check 'removed_sidebar_updated' ([bool](Wait-Value {(Find-Row '^Add-on store$') -and !(Find-Row '^RustyNotes$' -MaxX $leftEnd)} 15))
 Snapshot-UI 'sidebar-removed'
 Stage 'Korean sidebar rendering'
 $null=$app.CloseMainWindow()
 if(!$app.WaitForExit(5000)){Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue}
 $cfg=Join-Path $profile 'settings.toml'
 $text=Get-Content $cfg -Raw
 $localized=$text -replace '(?m)^language\s*=\s*"[^"]+"','language = "ko-KR"'
 if($localized -eq $text){$localized += [Environment]::NewLine+'language = "ko-KR"'}
 $localized|Set-Content $cfg -Encoding utf8NoBOM
 $app=Start-Process -FilePath $exe -ArgumentList @($data) -PassThru
 Check 'korean_candidate_started' ([bool](Wait-Value {$h=MainHwnd;if($h -ne [IntPtr]::Zero){$h}} 40))
 $null=[Bd1312]::ShowWindow((MainHwnd),3)
 Focus-Main
 Check 'korean_addon_store_label' ([bool](Sidebar-Row '^추가 기능 스토어$' 12))
 Check 'korean_installed_rdc_row' ([bool](Sidebar-Row '^RUSTY-RDC$' 12))
 Snapshot-UI 'sidebar-korean'
 Stage 'Native open and closed folder tree'
 $null=$app.CloseMainWindow()
 if(!$app.WaitForExit(5000)){Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue}
 $cfg=Join-Path $profile 'settings.toml'
 $text=Get-Content $cfg -Raw
 $text=$text -replace '(?m)^language\s*=\s*"[^"]+"','language = "en"'
 $text=$text -replace '(?m)^sidebar_tree\s*=\s*false','sidebar_tree = true'
 $text|Set-Content $cfg -Encoding utf8NoBOM
 $inner=Join-Path $data 'original-folder\child'
 $app=Start-Process -FilePath $exe -ArgumentList @($inner) -PassThru
 Check 'native_tree_app_started' ([bool](Wait-Value {$h=MainHwnd;if($h -ne [IntPtr]::Zero){$h}} 40))
 $null=[Bd1312]::ShowWindow((MainHwnd),3)
 Focus-Main
 $sidebar=Find-Row '^Sidebar$';$leftEnd=if($sidebar){$r=$sidebar.Current.BoundingRectangle;[int]($r.Left+$r.Width)}else{(Box (MainHwnd))[0]+340}
 $row=Wait-Value {Find-Row '^original-folder$' -MaxX $leftEnd -Type 'ControlType.TreeItem'} 20
 Check 'native_tree_folder_visible' ([bool]$row)
 Check 'native_tree_child_expanded' ([bool](Wait-Value {Find-Row '^child$' -MaxX $leftEnd -Type 'ControlType.TreeItem'} 10))
 $mb=Box (MainHwnd)
 $scale=[Bd1312]::GetDpiForWindow((MainHwnd))/96.0
 $level=(@((Join-Path $data 'original-folder').Substring(([IO.Path]::GetPathRoot($data)).Length).Split('\'))).Count
 function Match-StockIcon([string]$Name,[int]$Id,[int]$Side) {
  $refName=if($Side -le 16){"257-$Id.png"}else{"256-$Id.png"}
  $ref=Join-Path $oracle $refName
  # The runner's actual stock icon is used as the visual reference (including when IDs share artwork).
  $img=[Drawing.Bitmap]::new($ref)
  try{
   $scaled=[Drawing.Bitmap]::new($img,$Side,$Side)
   try{
    $row=[Drawing.Bitmap]::new((Join-Path $evidence "$Name-row.png"))
    try{
     $samples=@(for($py=0;$py -lt $Side;$py++){for($px=0;$px -lt $Side;$px++){
      $c=$scaled.GetPixel($px,$py);if($c.A -ge 224){[pscustomobject]@{x=$px;y=$py;r=[int]$c.R;g=[int]$c.G;b=[int]$c.B}}
     }})
     if($samples.Count -lt 20){throw 'Stock reference has too few opaque pixels'}
     $top=[Math]::Max(0,[int](($row.Height-$Side)/2)-3)
     $bottom=[Math]::Min($row.Height-$Side,$top+6)
     $best=$null
     for($y=$top;$y -le $bottom;$y++){for($x=0;$x -le [Math]::Min(240,$row.Width-$Side);$x++){
      $sum=0.0;$matches=0
      foreach($sample in $samples){
       $c=$row.GetPixel($x+$sample.x,$y+$sample.y)
       $d=([Math]::Abs([int]$c.R-$sample.r)+[Math]::Abs([int]$c.G-$sample.g)+[Math]::Abs([int]$c.B-$sample.b))/3.0
       $sum+=$d;if($d -le 28){$matches++}
      }
      $mean=$sum/$samples.Count
      if(!$best -or $mean -lt $best.mean){$best=[ordered]@{x=$x;y=$y;mean=[Math]::Round($mean,3);ratio=[Math]::Round($matches/$samples.Count,4);opaque_pixels=$samples.Count;id=$Id}}
     }}
     if(!$best){throw 'No icon crop within visible row'}
     $found=$row.Clone([Drawing.Rectangle]::new($best.x,$best.y,$Side,$Side),[Drawing.Imaging.PixelFormat]::Format32bppArgb)
     try{$found.Save((Join-Path $evidence "$Name-icon.png"),[Drawing.Imaging.ImageFormat]::Png)}finally{$found.Dispose()}
     if(!$proof.Contains('stock_visual')){$proof.stock_visual=[ordered]@{}}
     $proof.stock_visual[$Name]=$best
     Check "$Name-native-pixel-match" ($best.mean -le 38 -and $best.ratio -ge 0.65)
    }finally{$row.Dispose()}
   }finally{$scaled.Dispose()}
  }finally{$img.Dispose()}
 }
 function Capture-TreeRow([string]$Name,[int]$Id){
  $r=(Find-Row '^original-folder$' -MaxX $leftEnd -Type 'ControlType.TreeItem').Current.BoundingRectangle
  $null=[Bd1312]::SetCursorPos(($mb[2]-100),($mb[1]+50));Start-Sleep -Milliseconds 600
  $bounds=@([int]$r.Left,[int]$r.Top,[int]($r.Right),[int]($r.Bottom))
  Shot "$Name-row" $bounds
  $side=[int][math]::Round(16*$scale)
  Match-StockIcon $Name $Id $side
 }
 Capture-TreeRow 'folder-open' 4
 Snapshot-UI 'tree-open'
 $r=$row.Current.BoundingRectangle
 Click-At ([int]($r.Left+(16+16*$level)*$scale)) ([int]($r.Top+$r.Height/2))
 Check 'native_tree_child_collapsed' ([bool](Wait-Value {!(Find-Row '^child$' -MaxX $leftEnd -Type 'ControlType.TreeItem')} 10))
 Capture-TreeRow 'folder-closed' 3
 Snapshot-UI 'tree-closed'
 $proof['native_os_small_distinct']=$stockOracle.small_distinct
 $proof['native_os_large_distinct']=$stockOracle.large_distinct
 $proof['rendered_icon_pair_distinct']=((Get-FileHash (Join-Path $evidence 'folder-open-icon.png')).Hash -ne (Get-FileHash (Join-Path $evidence 'folder-closed-icon.png')).Hash)
 $proof.pass=(!(($proof.checks.Values -contains $false)) -and !$proof['new_error'])
}catch{
 $proof.error=$_.ToString();$proof['error_stack']=$_.ScriptStackTrace
 Write-Host "QA error: $($proof.error)"
 if($app -and !$app.HasExited){try{Snapshot-UI 'failure'}catch{}}
}finally{
 if($app -and !$app.HasExited){$null=$app.CloseMainWindow();if(!$app.WaitForExit(5000)){Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue}}
 if($server -and !$server.HasExited){Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue}
 $proof|ConvertTo-Json -Depth 12|Set-Content (Join-Path $evidence 'home-proof.json') -Encoding UTF8
 $proof|ConvertTo-Json -Depth 12
}
if(!$proof.pass){exit 1}
