# Disposable Windows CI only. Prove 1.3.11 fresh Setup, native 1.3.10 update, or Setup while 1.3.10 is running.
param([ValidateSet('fresh','native_update','setup_upgrade')][string]$Scenario,[string]$Version='1.3.11')
$ErrorActionPreference = 'Stop'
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
function Get-AppProcesses { @(Get-Process -Name bd-explorer-rf -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($target,[StringComparison]::OrdinalIgnoreCase) }) }
function Stop-App {
    foreach ($p in @(Get-AppProcesses)) {
        if (!$p.HasExited) {
            $null = $p.CloseMainWindow()
            if (!$p.WaitForExit(10000)) { Stop-Process -Id $p.Id -Force; $null = $p.WaitForExit(5000) }
        }
    }
    if (@(Get-AppProcesses).Count) { throw 'Previous owned app did not exit.' }
}
function Start-App {
    $null = Start-Process -FilePath $exe -PassThru -ArgumentList (Quote $fixture)
    for ($i = 0; $i -lt 60; $i++) {
        $process = @(Get-AppProcesses | Where-Object Path -eq $exe | Where-Object MainWindowHandle -ne 0 | Select-Object -First 1)
        if ($process.Count) { return $process[0] }
        Start-Sleep -Milliseconds 500
    }
    throw 'Application main window was not observed after launch.'
}
function Assert-Version([string]$Expected) {
    $actual = (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion
    if ($actual -notmatch ('^' + [regex]::Escape($Expected) + '(?:$|[.+-])')) { throw "Expected installed $Expected, got '$actual'." }
    return $actual
}
function Assert-Fixture {
    $parsed = & python -c "import sys,tomllib,json; d=tomllib.load(open(sys.argv[1],'rb')); print(json.dumps({k:d.get(k) for k in ['theme','language','pinned','name_index','run_in_background','hide_tray_icon']}))" $settings
    if ($LASTEXITCODE) { throw 'Settings fixture could not be parsed.' }
    $cfg = $parsed | ConvertFrom-Json
    if ($cfg.theme -ne 'light' -or $cfg.language -ne 'en' -or $cfg.run_in_background -ne $false -or $cfg.name_index -ne $true -or $cfg.hide_tray_icon -ne $true -or $fixturePin -notin @($cfg.pinned)) { throw "Settings or favorite changed unexpectedly: $parsed" }
}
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
            if ($link.TargetPath -notin @($exe, (Join-Path $target 'BD Explorer.exe'))) { continue }
            $ns = $shell.NameSpace($dir)
            $entry = if ($ns) { $ns.ParseName($name) } else { $null }
            $id = if ($entry) { $entry.ExtendedProperty('System.AppUserModel.ID') } else { '' }
            if (!$id) { $id = [BdLinkProperties]::AppId($path) }
            [ordered]@{ path=$path; name=$name; target=$link.TargetPath; args=$link.Arguments; workdir=$link.WorkingDirectory; icon=$link.IconLocation; aumid=[string]$id }
        }
    }
}
function Assert-InstalledPayload {
    . ./scripts/verify-argus-staging.ps1
    $null = Get-VerifiedArgusBundle (Join-Path $installed 'argus')
    foreach($file in $report.files){
        $item=Get-Item -LiteralPath (Join-Path $installed $file.name)
        if($item.Length-ne$file.bytes -or (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash.ToLowerInvariant()-cne$file.sha256){throw "Installed payload differs: $($file.name)"}
    }
    if((Get-FileHash -LiteralPath (Join-Path $target 'BD Explorer.exe') -Algorithm SHA256).Hash.ToLowerInvariant()-cne$report.launcher_sha256){throw 'Installed launcher differs'}
}
function Assert-ShellDefaults {
    $after = @(Get-ShellDefaults)
    if (Compare-Object $before $after -CaseSensitive) { throw 'Windows shell defaults changed during disposable CI test.' }
}
$before = @(Get-ShellDefaults)
$target = Join-Path $env:LOCALAPPDATA 'bd-explorer-rf'
$installed = Join-Path $target 'current'
$exe = Join-Path $installed 'bd-explorer-rf.exe'
$profileDir = Join-Path $env:APPDATA 'bd-explorer-rf'
$settings = Join-Path $profileDir 'settings.toml'
$indexDir = Join-Path $target 'index'
if (Test-Path -LiteralPath $target) { throw 'Unexpected existing test installation.' }
if (Test-Path -LiteralPath $profileDir) { throw 'Unexpected existing test profile.' }

$report=Get-Content deliverable/build-proof.json -Raw|ConvertFrom-Json -AsHashtable
$setup=Get-Item -LiteralPath (Join-Path deliverable "BD-Explorer-$Version-x64-Setup.exe")
$setupLog=Join-Path $env:RUNNER_TEMP 'bd-setup.log'
if($setup.Length-ne$report.setup_bytes -or (Get-FileHash -LiteralPath $setup.FullName -Algorithm SHA256).Hash.ToLowerInvariant()-cne$report.setup_sha256){throw 'New exact Setup bytes differ'}
function Assert-LocalizedLinks {
    Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public static class BdLocale { [DllImport("kernel32.dll")] public static extern ushort GetUserDefaultUILanguage(); }' -ErrorAction SilentlyContinue
    $uiLang=[BdLocale]::GetUserDefaultUILanguage()
    $expected=if(($uiLang -band 0x03ff)-eq0x12){'BD 탐색기.lnk'}else{'BD Explorer.lnk'}
    $links=@()
    for($i=0;$i-lt24;$i++){
        $links=@(Get-OwnedLinks)
        if($links.Count -and !@($links|Where-Object name -cne $expected).Count -and !@($links|Where-Object aumid -cne 'velopack.bd-explorer-rf').Count){break}
        Start-Sleep -Milliseconds 500
    }
    if(!$links.Count -or @($links|Where-Object name -cne $expected).Count -or @($links|Where-Object aumid -cne 'velopack.bd-explorer-rf').Count){throw 'Localized shortcut or stable AUMID differs'}
    $report['windows_ui_lang']='{0:x4}' -f $uiLang
    $report['expected_localized_link']=$expected
    $report['shortcuts']=$links
    $report['shortcut_names_match_locale']=$true
    $report['owned_shortcut_aumid_verified']=$true
}
if($Scenario-eq'fresh'){
    try{
        Invoke-Wait $setup.FullName @('--silent','--log',(Quote $setupLog))
        $report['fresh_installed_version']=Assert-Version $Version
        Assert-InstalledPayload
        $links=@(Get-OwnedLinks)
        if(!$links.Count){throw 'No owned installed shortcut found'}
        $null=Start-Process -FilePath $links[0].path
        $visible=$false
        for($i=0;$i-lt60;$i++){
            if(@(Get-AppProcesses|Where-Object {$_.Path-ieq$exe -and $_.MainWindowHandle-ne0}).Count){$visible=$true;break}
            Start-Sleep -Milliseconds 500
        }
        if(!$visible){throw 'No application window after launch from owned shortcut'}
        $report['fresh_window_from_shortcut']=$true
        Assert-LocalizedLinks
        Assert-ShellDefaults
        Stop-App
        $report['fresh_setup_verified']=$true
    }finally{
        $report|ConvertTo-Json -Depth 12|Set-Content -LiteralPath deliverable/build-proof.json -Encoding utf8NoBOM
        Stop-App
    }
    return
}

$fixture = (New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP 'bd-explorer-ci-fixture')).FullName
$fixturePin = (New-Item -ItemType Directory -Path (Join-Path $fixture 'favorite-keep')).FullName
$null = New-Item -ItemType Directory -Path (Join-Path $fixture 'nested')
1..25 | ForEach-Object { if ($_ -eq 13) {'BDRF_SOURCE_PROBE_12345'} else {"context line $_"} } | Set-Content (Join-Path $fixture 'alpha-source.asp') -Encoding UTF8
'filename fixture' | Set-Content (Join-Path $fixture 'nested/filename-probe.txt')
'not a matching source' | Set-Content (Join-Path $fixture 'beta-decoy.txt')
$null = New-Item -ItemType Directory -Path $profileDir
$pinJson = ConvertTo-Json -InputObject $fixturePin -Compress
$now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
@(
    'theme = "light"', 'language = "en"', 'default_view = "details"', 'restore_session = false',
    'run_in_background = false', 'hide_tray_icon = true', 'catch_explorer_windows = false',
    'name_index = true', 'sidebar_tree = false', 'auto_update = false', 'quick_setup_closed = true', "first_start_ms = $now",
    'tips_done = ["background"]', "pinned = [$pinJson]"
) | Set-Content -LiteralPath $settings -Encoding utf8NoBOM
$env:RUSTYFILES_INDEX_ROOTS = $fixture
$env:RUST_LOG = 'info'
$oldSetup = (Get-Item -LiteralPath 'prior-setup/BD-Explorer-1.3.10-x64-Setup.exe').FullName
if ((Get-FileHash $oldSetup -Algorithm SHA256).Hash -cne 'B967BAE0747E36CF3DBA96B8280A34B0BFE3E2EF8BE8402606F57933DED553B0') { throw 'Prior verified 1.3.10 setup checksum mismatch.' }
$oldLog = Join-Path $env:RUNNER_TEMP 'bd-prior-setup.log'
$applyLog = Join-Path $env:RUNNER_TEMP 'bd-native-apply.log'
try {
    Invoke-Wait $oldSetup @('--silent','--installto',(Quote $target),'--log',(Quote $oldLog))
    $report['old_installed_version'] = Assert-Version '1.3.10'
    $oldApp = Start-App
    $report['prior_main_window_found'] = $true
    $saved = @()
    for ($i = 0; $i -lt 90; $i++) {
        $saved = @(Get-ChildItem -LiteralPath $indexDir -Filter '*.rfidx' -File -ErrorAction SilentlyContinue)
        if ($saved.Count -and $saved[0].Length -gt 0) { break }
        Start-Sleep -Seconds 1
    }
    if (!$saved.Count -or !$saved[0].Length) { throw 'The previous installed app did not create the fixture name index.' }
    if($Scenario-eq'native_update'){Stop-App}
    Assert-Fixture
    $indexBefore = @(Get-ChildItem -LiteralPath $indexDir -Filter '*.rfidx' -File | ForEach-Object { [ordered]@{ name=$_.Name; bytes=$_.Length; sha256=(Get-FileHash $_.FullName -Algorithm SHA256).Hash } })
    $linksBefore = @(Get-OwnedLinks)
    Assert-ShellDefaults
    if($Scenario-eq'native_update'){
        $full=Get-Item -LiteralPath (Join-Path deliverable $report.full_package)
        if($full.Length-ne$report.full_package_bytes -or (Get-FileHash -LiteralPath $full.FullName -Algorithm SHA256).Hash.ToLowerInvariant()-cne$report.full_package_sha256){throw 'Native update package digest differs'}
        Invoke-Wait (Join-Path $target 'Update.exe') @('--silent','--log',(Quote $applyLog),'apply','--norestart','--package',(Quote $full.FullName))
        $report['native_update_version']=Assert-Version $Version
    }else{
        if($oldApp.HasExited){throw 'Prior app no longer running for direct Setup test'}
        Invoke-Wait $setup.FullName @('--silent','--installto',(Quote $target),'--log',(Quote $setupLog))
        if(!$oldApp.WaitForExit(12000)){throw 'Setup did not close running old process'}
        $report['prior_process_stopped_by_setup']=$true
        $report['setup_upgrade_version']=Assert-Version $Version
    }
    Assert-Fixture
    Assert-InstalledPayload
    $changed=@($indexBefore|Where-Object{
        $p=Join-Path $indexDir $_['name']
        !(Test-Path -LiteralPath $p -PathType Leaf) -or (Get-FileHash $p -Algorithm SHA256).Hash-ne$_['sha256']
    })
    if($Scenario-eq'native_update' -and $changed.Count){throw 'Native update modified prior name index'}
    $report['saved_index_preserved_on_apply']=!$changed.Count
    $report['index_before'] = $indexBefore
    $app = Start-App
    $report['main_window_found'] = $true
    $report['settings_and_favorite_preserved'] = $true
    Start-Sleep -Seconds 7
    Assert-Fixture
    Assert-ShellDefaults
    $report['index_loaded_after_apply'] = [bool](Select-String -LiteralPath (Join-Path $profileDir 'rustyfiles.log') -Pattern ('indexer: '+[regex]::Escape($fixture)+' loaded,') -Quiet -ErrorAction SilentlyContinue)
    $report['shortcuts_before'] = $linksBefore
    $report['shortcuts_after_native_update'] = @(Get-OwnedLinks)
    # This runner already demonstrated real UIA, physical mouse and desktop-composed screenshots.
    if($Scenario-eq'native_update'){
    $null = New-Item -ItemType Directory -Path ui-proof -Force
    & pwsh -NoProfile -File scripts/ci/bd-rf-ui-smoke.ps1 -Target $target -Fixture $fixture -OutputDirectory (Resolve-Path ui-proof).Path
    $report['uia_exit_code'] = $LASTEXITCODE
    if (!(Test-Path ui-proof/ui-proof.json)) { throw 'Missing actual GUI proof output' }
    if (Test-Path ui-proof/ui-proof.json) {
        $report['uia'] = Get-Content ui-proof/ui-proof.json -Raw | ConvertFrom-Json -AsHashtable
        $required = @('prewarm_before_click','prewarm_hidden','prewarm_reused','task_sidebar_only','sidebar_below_recycle','one_guest','popup_owned_correctly','legible_light','keyboard_focus_guest','keyboard_query_screenshot','explorer_plus_no_task_tab','parked_after_plus','same_guest_after_return','second_close','reuse_after_close','close_main_stops_guest','dark_tested','dark_close','light_theme_match','dark_theme_match','same_guest_after_inactive','drive_tree_pass','drive_return_same_guest','tray_hidden_while_open','resident_after_close','tray_hidden_while_resident')
        $bad = @($required | Where-Object { !$report['uia'][$_] })
        if ($bad.Count) { throw "Owned popup GUI proof failed: $($bad -join ', ') (review captured evidence)" }
    }
    }
    Stop-App
    Assert-Version $Version | Out-Null
    Assert-InstalledPayload
    Assert-Fixture
    $linksAfter = @(Get-OwnedLinks)
    $report['shortcuts_after_update'] = $linksAfter
    Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public static class BdLocale { [DllImport("kernel32.dll")] public static extern ushort GetUserDefaultUILanguage(); }'
    $uiLang = [BdLocale]::GetUserDefaultUILanguage()
    $expectedName = if (($uiLang -band 0x03ff) -eq 0x12) {'BD 탐색기.lnk'} else {'BD Explorer.lnk'}
    $report['windows_ui_lang'] = '{0:x4}' -f $uiLang
    $report['expected_localized_link'] = $expectedName
    $report['shortcut_names_match_locale'] = $linksAfter.Count -gt 0 -and @($linksAfter | Where-Object name -ne $expectedName).Count -eq 0
    $report['owned_shortcut_aumid_verified'] = $linksAfter.Count -gt 0 -and @($linksAfter | Where-Object aumid -ne 'velopack.bd-explorer-rf').Count -eq 0
    if (!$report['shortcut_names_match_locale']) { throw 'Owned shortcuts do not match actual Windows UI language.' }
    if (!$report['owned_shortcut_aumid_verified']) { throw 'Owned shortcut AUMID differs from installed package.' }
    Assert-ShellDefaults
    $report['installed_hashes_match'] = $true
    $report['argus_bundle_verified'] = $true
    $report['shell_defaults_unchanged'] = $true
    $report['checked_user_registry_values'] = $before.Count
    $report['scenario_verified']=$true
} finally {
    $report | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath deliverable/build-proof.json -Encoding utf8NoBOM
    Write-Host ($report | ConvertTo-Json -Depth 12 -Compress)
    if (Test-Path (Join-Path $profileDir 'rustyfiles.log')) { Copy-Item (Join-Path $profileDir 'rustyfiles.log') (Join-Path $env:RUNNER_TEMP 'bd-upgrade-app.log') }
    Stop-App
}
