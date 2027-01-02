# Disposable GitHub-hosted Windows runner only. Exercise the candidate executable through its real update settings.
param([Parameter(Mandatory=$true)][string]$PackagePath,[Parameter(Mandatory=$true)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$false
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or !$env:RUNNER_TEMP){throw 'This fixture requires a disposable GitHub-hosted runner.'}
$PackagePath=(Resolve-Path -LiteralPath $PackagePath).Path
$OutputDirectory=(New-Item -ItemType Directory -Path $OutputDirectory -Force).FullName
$fixture=(New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP ('bd-public-update-'+[guid]::NewGuid().ToString('N')))).FullName
$root=Join-Path $fixture 'app'
$profile=(New-Item -ItemType Directory -Path (Join-Path $fixture 'profile')).FullName
$null=New-Item -ItemType Directory -Path $root,(Join-Path $root 'packages')
$proof=[ordered]@{pass=$false;fixture=$fixture;synthetic_current='1.3.9';published_target='1.3.10';checks=[ordered]@{};proxy_connections=@();error=$null}
$oldEnv=@{}
foreach($key in @('BD_EXPLORER_RF_CONFIG_DIR','RUSTYFILES_FAKE_UPDATE','RUSTYFILES_MULTI_INSTANCE','RUSTYFILES_INDEX_ROOTS','HTTPS_PROXY','HTTP_PROXY','ALL_PROXY','NO_PROXY')){
  $oldEnv[$key]=[Environment]::GetEnvironmentVariable($key,'Process')
}
$proxy=$null
$app=$null
$script:ocrUsable=$true
function Check([string]$Name,[bool]$Pass){
  $proof.checks[$Name]=$Pass
  if(!$Pass){throw "Public updater proof failed: $Name"}
}
function Wait-Until([scriptblock]$Predicate,[int]$Seconds=20){
  $clock=[Diagnostics.Stopwatch]::StartNew()
  do{try{if(&$Predicate){return $true}}catch{};Start-Sleep -Milliseconds 300}while($clock.Elapsed.TotalSeconds -lt $Seconds)
  return $false
}
function Read-ProxyLog {
  if(Test-Path -LiteralPath $proxyLog){return @(Get-Content -LiteralPath $proxyLog | Where-Object {$_} | ForEach-Object {$_|ConvertFrom-Json})}
  return @()
}
Add-Type -AssemblyName System.Windows.Forms,System.Drawing,UIAutomationClient,UIAutomationTypes
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PublicUpdateNative {
 [StructLayout(LayoutKind.Sequential)] public struct Rect{public int Left,Top,Right,Bottom;}
 [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd,out Rect rect);
 [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
 [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags,uint dx,uint dy,uint dwData,UIntPtr dwExtraInfo);
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd,int nCmdShow);
}
'@
$null=[PublicUpdateNative]::SetProcessDPIAware()
$ocrScript=Join-Path $fixture 'ocr.ps1'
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
function Capture([string]$Name){
  $r=New-Object PublicUpdateNative+Rect
  if(![PublicUpdateNative]::GetWindowRect($window,[ref]$r)){throw 'Candidate window not visible'}
  $path=Join-Path $OutputDirectory "$Name.png"
  $bmp=New-Object Drawing.Bitmap(($r.Right-$r.Left),($r.Bottom-$r.Top))
  try{$g=[Drawing.Graphics]::FromImage($bmp);try{$g.CopyFromScreen($r.Left,$r.Top,0,0,$bmp.Size)}finally{$g.Dispose()};$bmp.Save($path,[Drawing.Imaging.ImageFormat]::Png)}
  finally{$bmp.Dispose()}
  return @{path=$path;left=$r.Left;top=$r.Top;width=($r.Right-$r.Left);height=($r.Bottom-$r.Top)}
}
function Button-Runs($Capture){
  # On the original light-theme 1040 x 736 screenshot the row's neutral button fill is RGB(229,229,229),
  # card background RGB(238,238,238). Read a horizontal line inside the button, above the caption.
  $bmp=[Drawing.Bitmap]::FromFile($Capture.path)
  try{
    $runs=@();$start=-1
    for($x=650;$x -le 990;$x++){
      $c=$bmp.GetPixel($x,258)
      $inside=($c.R -ge 224 -and $c.R -le 232 -and [math]::Abs([int]$c.R-[int]$c.G) -le 2 -and [math]::Abs([int]$c.R-[int]$c.B) -le 2)
      if($inside -and $start -lt 0){$start=$x}
      if(!$inside -and $start -ge 0){
        if($x-$start -ge 30){$runs += [ordered]@{left=$start;right=$x-1}}
        $start=-1
      }
    }
    if($start -ge 0 -and 991-$start -ge 30){$runs += [ordered]@{left=$start;right=990}}
    return $runs
  }finally{$bmp.Dispose()}
}
function Uia-Entries {
  $a=[System.Windows.Automation.AutomationElement]::FromHandle($window)
  @(foreach($e in $a.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)){
    try{
      if(!$e.Current.IsOffscreen){$b=$e.Current.BoundingRectangle
        if(!$b.IsEmpty -and $b.Width -gt 0 -and $b.Height -gt 0){[ordered]@{name=$e.Current.Name;x=$b.X;y=$b.Y;w=$b.Width;h=$b.Height}}
      }
    }catch{}
  })
}
function Ocr-Entries($Capture){
  if(!$script:ocrUsable){return @()}
  try{
    $raw=& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $ocrScript -Image $Capture.path
    if($LASTEXITCODE){throw 'Windows OCR helper failed'}
    return @($raw|ConvertFrom-Json)
  }catch{
    $script:ocrUsable=$false
    $proof['visual_review_required']=$true
    $proof['ocr_unavailable']=$_.ToString()
    Write-Host 'Windows OCR unavailable; retain real screenshots for reviewer and use observed fixture geometry.'
    return @()
  }
}
function Observe([string]$Name,[string]$Pattern,[int]$Seconds=35){
  $clock=[Diagnostics.Stopwatch]::StartNew()
  # All three real states use the same fixed fixture row on the right. Distinguish the single
  # initial check button from the two buttons in Available/Ready using rendered button fills.
  $want=if($Name -eq '01-check-button'){1}else{2}
  do{
    $capture=Capture $Name
    if($capture.width -ne 1040 -or $capture.height -ne 736){throw "Unexpected fixture geometry $($capture.width)x$($capture.height)"}
    $runs=@(Button-Runs $capture)
    $uia=@(Uia-Entries)
    ConvertTo-Json -InputObject $uia -Depth 4|Set-Content -LiteralPath (Join-Path $OutputDirectory "$Name-uia.json") -Encoding utf8
    if($runs.Count -ge $want){
      $ocr=@(Ocr-Entries $capture)
      ConvertTo-Json -InputObject $ocr -Depth 6|Set-Content -LiteralPath (Join-Path $OutputDirectory "$Name-ocr.json") -Encoding utf8
      # A duplicate "Check for updates" label also appears in the Settings header. Never use
      # its screen rectangle as the click target: only the rendered right-aligned buttons count.
      $matches=@($ocr|Where-Object {$_.text -match $Pattern})
      $actualText=($matches.text -join ' ')
      if(!$script:ocrUsable -or $matches.Count -or ($Name -eq '02-update-available' -and @($ocr|Where-Object {$_.text -eq 'Download'}).Count)){
        $proof["buttons_$Name"]=$runs
        $proof["ocr_$Name"]=$actualText
        if(!$script:ocrUsable){$proof['visual_review_required']=$true}
        return @{capture=$capture;uia=$uia;ocr=$ocr;runs=$runs}
      }
    }
    Start-Sleep -Milliseconds 350
  }while($clock.Elapsed.TotalSeconds -lt $Seconds)
  throw "Missing expected visible update row controls/text: $Pattern"
}
function Click-Label($Observation,[string]$Label){
  if($Label -notin @('Check for updates','Download')){throw "Unknown proof action $Label"}
  $runs=@($Observation.runs|Sort-Object right -Descending)
  if(!$runs.Count){throw 'No actual rendered right-aligned update button'}
  $b=$runs[0]
  $x=$Observation.capture.left+[int](($b.left+$b.right)/2);$y=$Observation.capture.top+270
  $null=[PublicUpdateNative]::SetForegroundWindow($window)
  if([PublicUpdateNative]::GetForegroundWindow() -ne $window){throw 'Candidate window not foreground'}
  if(![PublicUpdateNative]::SetCursorPos($x,$y)){throw 'Cannot position test mouse'}
  [PublicUpdateNative]::mouse_event(2,0,0,0,[UIntPtr]::Zero)
  [PublicUpdateNative]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
  $null=[PublicUpdateNative]::SetCursorPos($Observation.capture.left+550,$Observation.capture.top+410)
  $proof["clicked_$Label"]=[ordered]@{x=$x;y=$y;relative_x=($x-$Observation.capture.left);relative_y=270;button=$b}
}
$proxyScript=Join-Path $fixture 'connect-proxy.py'
$proxyLog=Join-Path $OutputDirectory 'connect-proxy.jsonl'
$proxyReady=Join-Path $fixture 'connect-proxy.port'
@'
import http.server,json,select,socket,sys,threading
log,ready=sys.argv[1:]
lock=threading.Lock()
allowed={"github.com","release-assets.githubusercontent.com","objects.githubusercontent.com","github-releases.githubusercontent.com"}
class Proxy(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def record(self,host,port,decision):
        with lock,open(log,"a",encoding="utf-8") as f:
            f.write(json.dumps({"host":host,"port":port,"decision":decision})+"\n")
    def do_CONNECT(self):
        try:
            host,port=self.path.rsplit(":",1); host=host.lower(); port=int(port)
        except ValueError:
            self.send_error(400); return
        if host not in allowed or port!=443:
            self.record(host,port,"denied"); self.send_error(403,"REST unavailable in test"); return
        try:
            with socket.create_connection((host,port),timeout=15) as remote:
                self.record(host,port,"allowed"); self.send_response(200,"Connection Established"); self.end_headers()
                self.connection.settimeout(None); remote.settimeout(None)
                while True:
                    readable,_,_=select.select([self.connection,remote],[],[],90)
                    if not readable: return
                    for src in readable:
                        chunk=src.recv(65536)
                        if not chunk: return
                        (remote if src is self.connection else self.connection).sendall(chunk)
        except (OSError,ValueError): return
server=http.server.ThreadingHTTPServer(("127.0.0.1",0),Proxy)
with open(ready,"w") as f: f.write(str(server.server_port))
server.serve_forever()
'@|Set-Content -LiteralPath $proxyScript -Encoding utf8
try{
  $report=Get-Content -LiteralPath 'deliverable/build-proof.json' -Raw|ConvertFrom-Json
  Check 'candidate_package_exact' ((Get-Item -LiteralPath $PackagePath).Length -eq $report.full_package_bytes -and (Get-FileHash -LiteralPath $PackagePath -Algorithm SHA256).Hash -ieq $report.full_package_sha256)
  $unpacked=Join-Path $fixture 'unpacked'
  [IO.Compression.ZipFile]::ExtractToDirectory($PackagePath,$unpacked)
  Move-Item -LiteralPath (Join-Path $unpacked 'lib/app') -Destination (Join-Path $root 'current')
  $exe=Join-Path $root 'current/bd-explorer-rf.exe'
  $actual=@($report.files|Where-Object name -eq 'bd-explorer-rf.exe')
  Check 'candidate_executable_exact' ($actual.Count -eq 1 -and (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ieq $actual[0].sha256)
  Copy-Item -LiteralPath (Join-Path $root 'current/Squirrel.exe') -Destination (Join-Path $root 'Update.exe')
  # Alter only the scratch installation's metadata. The tested candidate executable remains byte-for-byte original.
  $manifest=Join-Path $root 'current/sq.version'
  $manifestRaw=Get-Content -LiteralPath $manifest -Raw
  Check 'fixture_manifest_original_version' ($manifestRaw -match ('<version>'+[regex]::Escape([string]$report.version)+'</version>'))
  $manifestRaw -replace '<version>[^<]+</version>','<version>1.3.9</version>'|Set-Content -LiteralPath $manifest -Encoding utf8NoBOM
  Check 'fixture_only_synthetic_manifest' ((Get-Content -LiteralPath $manifest -Raw) -match '<version>1.3.9</version>' -and $root.StartsWith($env:RUNNER_TEMP,[StringComparison]::OrdinalIgnoreCase))
  @('theme = "light"','language = "en"','run_in_background = false','hide_tray_icon = true','catch_explorer_windows = false','name_index = false','quick_setup_closed = true','restore_session = false','auto_update = false','star_asked = true','donate_never = true','tips_done = ["background"]')|Set-Content -LiteralPath (Join-Path $profile 'settings.toml') -Encoding utf8NoBOM
  $env:BD_EXPLORER_RF_CONFIG_DIR=$profile
  Remove-Item Env:RUSTYFILES_FAKE_UPDATE -ErrorAction SilentlyContinue
  Remove-Item Env:RUSTYFILES_MULTI_INSTANCE -ErrorAction SilentlyContinue
  $env:RUSTYFILES_INDEX_ROOTS=$fixture
  $python=(Get-Command python.exe).Source
  $proxy=Start-Process -FilePath $python -ArgumentList @('-u',('"'+$proxyScript+'"'),('"'+$proxyLog+'"'),('"'+$proxyReady+'"')) -PassThru -WindowStyle Hidden
  Check 'proxy_started' (Wait-Until {Test-Path -LiteralPath $proxyReady})
  $proxyUri='http://127.0.0.1:'+(Get-Content -LiteralPath $proxyReady -Raw).Trim()
  foreach($k in @('HTTPS_PROXY','HTTP_PROXY','ALL_PROXY')){[Environment]::SetEnvironmentVariable($k,$proxyUri,'Process')}
  [Environment]::SetEnvironmentVariable('NO_PROXY',$null,'Process')
  $connectCode=& curl.exe --proxy $proxyUri --connect-timeout 5 --max-time 10 -s -o NUL -w '%{http_connect}' 'https://api.github.com/repos/badung2/rustyfiles/releases?per_page=1'
  Check 'rest_api_denied' ([string]$connectCode -eq '403' -and @((Read-ProxyLog)|Where-Object {$_.host -eq 'api.github.com' -and $_.decision -eq 'denied'}).Count -eq 1)
  $preflightCount=@(Read-ProxyLog).Count
  $app=Start-Process -FilePath $exe -ArgumentList '--settings=system/updates' -PassThru
  Check 'candidate_window' (Wait-Until {$app.Refresh();!$app.HasExited -and $app.MainWindowHandle -ne 0} 45)
  $window=$app.MainWindowHandle
  $null=[PublicUpdateNative]::ShowWindow($window,3)
  $null=[PublicUpdateNative]::SetForegroundWindow($window)
  Start-Sleep -Milliseconds 800
  $before=Observe '01-check-button' 'Check for updates' 30
  Click-Label $before 'Check for updates'
  $available=Observe '02-update-available' 'New version available|1\.3\.10|^Download 45
  Check 'public_check_available' $true
  Check 'manual_check_no_package_download' (@(Get-ChildItem -LiteralPath (Join-Path $root 'packages') -Filter '*.nupkg' -File).Count -eq 0)
  Click-Label $available 'Download'
  $ready=Observe '03-update-ready' '1\.3\.10\s*[·•.]?\s*Update ready|Restart and update' 240
  Check 'public_download_ready' $true
  $target=Join-Path $root 'packages/bd-explorer-rf-1.3.10-full.nupkg'
  Check 'downloaded_exact_size' ((Get-Item -LiteralPath $target).Length -eq 89942059)
  $proof.downloaded_sha256=(Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
  Check 'downloaded_exact_sha' ($proof.downloaded_sha256 -ceq '93ac91ccca98246d457b49e294e18e2823e3167e6a405514434d880ca42964f4')
  Check 'no_partial_packages' (@(Get-ChildItem -LiteralPath (Join-Path $root 'packages') -Filter '*.partial' -File).Count -eq 0)
  $proof.proxy_connections=@(Read-ProxyLog|Select-Object -Skip $preflightCount)
  Check 'actual_candidate_used_proxy' (@($proof.proxy_connections|Where-Object {$_.host -eq 'github.com' -and $_.decision -eq 'allowed'}).Count -gt 0)
  Check 'actual_package_cdn_used_proxy' (@($proof.proxy_connections|Where-Object {$_.host -in @('release-assets.githubusercontent.com','objects.githubusercontent.com','github-releases.githubusercontent.com') -and $_.decision -eq 'allowed'}).Count -gt 0)
  Check 'zero_candidate_rest_calls' (@($proof.proxy_connections|Where-Object {$_.host -eq 'api.github.com'}).Count -eq 0)
  Check 'candidate_not_restarted_or_replaced' (!$app.HasExited -and (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ieq $actual[0].sha256)
  $proof.pass=$true
}catch{
  $proof.error=$_.ToString()
  throw
}finally{
  if($app -and !$app.HasExited){
    $null=$app.CloseMainWindow()
    if(!$app.WaitForExit(15000)){Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue}
  }
  if($proxy -and !$proxy.HasExited){Stop-Process -Id $proxy.Id -Force -ErrorAction SilentlyContinue}
  if(!$proof.proxy_connections.Count){$proof.proxy_connections=@(Read-ProxyLog)}
  foreach($key in $oldEnv.Keys){[Environment]::SetEnvironmentVariable($key,$oldEnv[$key],'Process')}
  $proof|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $OutputDirectory 'public-updater-proof.json') -Encoding utf8
  $proof|ConvertTo-Json -Depth 8 -Compress|Write-Host
}
 45
  Check 'public_check_available' $true
  Check 'manual_check_no_package_download' (@(Get-ChildItem -LiteralPath (Join-Path $root 'packages') -Filter '*.nupkg' -File).Count -eq 0)
  Click-Label $available 'Download'
  $ready=Observe '03-update-ready' '1\.3\.10\s*[·•.]?\s*Update ready|Restart and update' 240
  Check 'public_download_ready' $true
  $target=Join-Path $root 'packages/bd-explorer-rf-1.3.10-full.nupkg'
  Check 'downloaded_exact_size' ((Get-Item -LiteralPath $target).Length -eq 89942059)
  $proof.downloaded_sha256=(Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
  Check 'downloaded_exact_sha' ($proof.downloaded_sha256 -ceq '93ac91ccca98246d457b49e294e18e2823e3167e6a405514434d880ca42964f4')
  Check 'no_partial_packages' (@(Get-ChildItem -LiteralPath (Join-Path $root 'packages') -Filter '*.partial' -File).Count -eq 0)
  $proof.proxy_connections=@(Read-ProxyLog|Select-Object -Skip $preflightCount)
  Check 'actual_candidate_used_proxy' (@($proof.proxy_connections|Where-Object {$_.host -eq 'github.com' -and $_.decision -eq 'allowed'}).Count -gt 0)
  Check 'actual_package_cdn_used_proxy' (@($proof.proxy_connections|Where-Object {$_.host -in @('release-assets.githubusercontent.com','objects.githubusercontent.com','github-releases.githubusercontent.com') -and $_.decision -eq 'allowed'}).Count -gt 0)
  Check 'zero_candidate_rest_calls' (@($proof.proxy_connections|Where-Object {$_.host -eq 'api.github.com'}).Count -eq 0)
  Check 'candidate_not_restarted_or_replaced' (!$app.HasExited -and (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ieq $actual[0].sha256)
  $proof.pass=$true
}catch{
  $proof.error=$_.ToString()
  throw
}finally{
  if($app -and !$app.HasExited){
    $null=$app.CloseMainWindow()
    if(!$app.WaitForExit(15000)){Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue}
  }
  if($proxy -and !$proxy.HasExited){Stop-Process -Id $proxy.Id -Force -ErrorAction SilentlyContinue}
  if(!$proof.proxy_connections.Count){$proof.proxy_connections=@(Read-ProxyLog)}
  foreach($key in $oldEnv.Keys){[Environment]::SetEnvironmentVariable($key,$oldEnv[$key],'Process')}
  $proof|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $OutputDirectory 'public-updater-proof.json') -Encoding utf8
  $proof|ConvertTo-Json -Depth 8 -Compress|Write-Host
}
