# Installs rustyfiles (and DirectLook, its Quick Look companion) for the current user (no admin rights needed):
#   - from a release zip: uses bd-explorer-rf.exe and bd-explorer-rf-directlook.exe next to this script
#   - from the source tree: builds the release binaries first (unless -NoBuild)
#   - copies both to %LOCALAPPDATA%\Programs\BDExplorerRF
#   - creates a Start Menu shortcut (and a desktop shortcut with -Desktop)
#   - -Default: also makes it the default file manager (folders and Win+E and the Recycle Bin and This PC open in rustyfiles;
#     same HKCU keys as Settings > Advanced, undone there or by -Uninstall)
# Uninstall: install.ps1 -Uninstall
param(
    [switch]$NoBuild,
    [switch]$Desktop,
    [switch]$Default,
    [switch]$Uninstall
)
$classes = "HKCU:\Software\Classes"
$winE = "$classes\CLSID\{52205fd8-5dfb-447d-801a-d0b52f2e83e1}"
$recycleBin = "$classes\CLSID\{645FF040-5081-101B-9F08-00AA002F954E}\shell\open"
$thisPc = "$classes\CLSID\{20D04FE0-3AEA-1069-A2D8-08002B30309D}\shell\open"
$fmKeys = @("$classes\Folder\shell\open", "$classes\Folder\shell\explore", $winE)
# zip (CompressedFolder) / 7z, rar, tar… (ArchiveFolder) verbs: older versions pointed them here
$archiveKeys = @("$classes\CompressedFolder\shell\open", "$classes\ArchiveFolder\shell\open")
function Set-Verb($key, $command) {
    New-Item -Path $key -Force | Out-Null
    Set-ItemProperty -Path $key -Name "(default)" -Value $command
    Set-ItemProperty -Path $key -Name "DelegateExecute" -Value ""
}
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$dest = Join-Path $env:LOCALAPPDATA "Programs\BDExplorerRF"
$product = if ([Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'ko') { 'BD 탐색기' } else { 'BD Explorer' }
$menuDir = Join-Path ([Environment]::GetFolderPath('Programs')) 'BDExplorerRF'
$startMenu = Join-Path $menuDir "$product.lnk"
$desktopDir = [Environment]::GetFolderPath("Desktop")
$desktopLnk = Join-Path $desktopDir "$product (RF).lnk"
$otherLanguage = if ($product -eq 'BD 탐색기') { 'BD Explorer' } else { 'BD 탐색기' }
$oldMenu = Join-Path $menuDir "$otherLanguage.lnk"
$oldDesktop = Join-Path $desktopDir "$otherLanguage (RF).lnk"
$app = Join-Path $dest 'bd-explorer-rf.exe'
$shell = New-Object -ComObject WScript.Shell
function Owned-Link($path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try {
        $link = $shell.CreateShortcut($path)
        if ($link.TargetPath -ieq $app -and -not $link.Arguments) { return $link }
    } catch { }
    return $null
}
function Localize-Link($path, $oldPath, [bool]$create) {
    $oldLink = Owned-Link $oldPath
    if (Test-Path -LiteralPath $path) {
        $ours = Owned-Link $path
        if (-not $ours) { Write-Warning "Keeping another shortcut at $path"; return }
        if ($oldLink -and $oldLink.WorkingDirectory -ieq $ours.WorkingDirectory -and $oldLink.Hotkey -eq $ours.Hotkey -and
            $oldLink.WindowStyle -eq $ours.WindowStyle -and $oldLink.IconLocation -ieq $ours.IconLocation -and
            ($oldLink.Description -eq $ours.Description -or $oldLink.Description -eq $otherLanguage)) {
            Remove-Item -LiteralPath $oldPath -ErrorAction SilentlyContinue
        }
        return
    }
    if ($oldLink) {
        Move-Item -LiteralPath $oldPath -Destination $path -ErrorAction Stop
        return
    }
    if ($create) {
        $lnk = $shell.CreateShortcut($path)
        $lnk.TargetPath = $app
        $lnk.WorkingDirectory = $dest
        $lnk.Description = $product
        $lnk.IconLocation = "$(Join-Path $env:WINDIR 'explorer.exe'),0"
        $lnk.Save()
    }
}

if ($Uninstall) {
    Get-Process bd-explorer-rf, bd-explorer-rf-directlook -ErrorAction SilentlyContinue | Stop-Process
    Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "BDExplorerRFDirectLook" -ErrorAction SilentlyContinue
    # default file manager: only our own overrides (folders must keep opening after uninstall)
    foreach ($k in $fmKeys) {
        $commandKey = if ($k -eq $winE) { "$k\LocalServer32" } else { "$k\command" }
        if ((Get-ItemProperty $commandKey -ErrorAction SilentlyContinue).'(default)' -like "*bd-explorer-rf.exe*") {
            Remove-Item $k -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    foreach ($k in @($recycleBin, $thisPc)) {
        if ((Get-ItemProperty "$k\command" -ErrorAction SilentlyContinue).'(default)' -like "*bd-explorer-rf*") {
            Remove-Item $k -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    foreach ($k in $archiveKeys) {
        if ((Get-ItemProperty "$k\command" -ErrorAction SilentlyContinue).'(default)' -like "*bd-explorer-rf*") {
            Remove-Item $k -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    # "opens archives" app registration (Default apps / Open with), made by the app itself
    Remove-Item "$classes\bd-explorer-rf.Archive" -Recurse -Force -ErrorAction SilentlyContinue
    foreach ($e in '.zip', '.7z', '.rar', '.tar', '.tgz', '.txz', '.tzst', '.tbz2', '.tbz') {
        Remove-ItemProperty "$classes\$e\OpenWithProgids" -Name "bd-explorer-rf.Archive" -ErrorAction SilentlyContinue
    }
    Remove-Item "HKCU:\Software\bd-explorer-rf" -Recurse -Force -ErrorAction SilentlyContinue
    Remove-ItemProperty "HKCU:\Software\RegisteredApplications" -Name "bd-explorer-rf" -ErrorAction SilentlyContinue
    # Open/Save dialogs: Windows' own come back (only our registrations go)
    foreach ($c in '{DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7}', '{C0B4E2F3-BA21-4773-8DBA-335EC946EB8B}') {
        $dllPath = (Get-ItemProperty "$classes\CLSID\$c\InprocServer32" -ErrorAction SilentlyContinue).'(default)'
        $forkDialogDir = Join-Path $env:LOCALAPPDATA 'bd-explorer-rf-dialog'
        if ($dllPath -like "$dest\rustyfiles_dialog.dll" -or $dllPath -like "$forkDialogDir\*\rustyfiles_dialog.dll" -or $dllPath -like "$forkDialogDir\rustyfiles_dialog.dll") {
            Remove-Item "$classes\CLSID\$c" -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    foreach ($path in @($startMenu, $oldMenu, $desktopLnk, $oldDesktop)) {
        if (Owned-Link $path) { Remove-Item -LiteralPath $path -ErrorAction SilentlyContinue }
    }
    Remove-Item $dest -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "$product was removed. Settings stay in %APPDATA%\bd-explorer-rf; delete that folder to remove them too."
    return
}

# a release zip has the programs next to this script; the source tree builds them
$zip = (Test-Path (Join-Path $PSScriptRoot "bd-explorer-rf.exe")) -and (Test-Path (Join-Path $PSScriptRoot "bd-explorer-rf-directlook.exe"))
if ($zip) {
    $exe = Join-Path $PSScriptRoot "bd-explorer-rf.exe"
    $dlExe = Join-Path $PSScriptRoot "bd-explorer-rf-directlook.exe"
    $dll = Join-Path $PSScriptRoot "rustyfiles_dialog.dll"
    $guard = Join-Path $PSScriptRoot "bd-explorer-rf-shellguard.exe"
    $elevated = Join-Path $PSScriptRoot "bd-explorer-rf-elevated.exe"
} else {
    if (-not $NoBuild) {
        Push-Location $root
        cargo build --release -p rf-app -p rf-dialog -p rf-shellguard -p rf-launcher -p rf-elevate
        if ($LASTEXITCODE -ne 0) { Pop-Location; throw "The build failed." }
        Pop-Location
    }
    $exe = Join-Path $root "target\release\bd-explorer-rf.exe"
    $dlExe = Join-Path $root "target\release\bd-explorer-rf-directlook.exe"
    $dll = Join-Path $root "target\release\rustyfiles_dialog.dll"
    # (the Dock hides Windows' taskbar through it, and gives it back if the Dock stops: issue 445)
    $guard = Join-Path $root "target\release\bd-explorer-rf-shellguard.exe"
    # (the switch "Features that need administrator rights" sets this helper up: without it beside the app the switch stays off)
    $elevated = Join-Path $root "target\release\bd-explorer-rf-elevated.exe"
}
foreach ($e in @($exe, $dlExe, $dll)) { if (-not (Test-Path $e)) { throw "Not found: $e (build with: cargo build --release -p rf-app -p rf-dialog -p rf-shellguard -p rf-launcher -p rf-elevate)" } }

New-Item -ItemType Directory $dest, $menuDir -Force | Out-Null
$running = @(Get-Process bd-explorer-rf, bd-explorer-rf-directlook -ErrorAction SilentlyContinue)
$running | Stop-Process -Force -ErrorAction SilentlyContinue
# Stop-Process doesn't wait: the exe stays locked until the process is really gone
$running | Wait-Process -Timeout 10 -ErrorAction SilentlyContinue
for ($try = 1; ; $try++) {
    try { Copy-Item $exe, $dlExe $dest -Force -ErrorAction Stop; break }
    catch {
        if ($try -ge 10) { throw }
        Start-Sleep -Milliseconds 500
    }
}
# the taskbar guard (a release zip of an older version may not have it)
if (Test-Path $guard) {
    try { Copy-Item $guard $dest -Force -ErrorAction Stop }
    catch { Write-Warning "bd-explorer-rf-shellguard.exe was not replaced (in use?): $_" }
} else { Write-Warning "bd-explorer-rf-shellguard.exe not found: without it the Dock cannot hide Windows' taskbar" }
# the administrator helper (a release zip of an older version may not have it)
if (Test-Path $elevated) {
    try { Copy-Item $elevated $dest -Force -ErrorAction Stop }
    catch { Write-Warning "bd-explorer-rf-elevated.exe was not replaced (in use?): $_" }
} else { Write-Warning "bd-explorer-rf-elevated.exe not found: without it the administrator switch in Settings cannot be turned on" }
# The dialog DLL may be loaded in running apps (when Open/Save dialogs are on): a loaded DLL
# can't be overwritten but can be renamed. Apps keep the old one; new dialogs load the new.
Get-ChildItem $dest -Filter "rustyfiles_dialog.old-*.dll" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
$dllDest = Join-Path $dest "rustyfiles_dialog.dll"
try { Copy-Item $dll $dllDest -Force -ErrorAction Stop }
catch {
    Rename-Item $dllDest ("rustyfiles_dialog.old-{0}.dll" -f [DateTime]::Now.Ticks) -ErrorAction Stop
    Copy-Item $dll $dllDest -Force -ErrorAction Stop
}

# Windows caches an exe's display name; drop ours so a new FileDescription shows up
$mui = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\MuiCache"
foreach ($n in 'bd-explorer-rf.exe', 'bd-explorer-rf-directlook.exe') {
    foreach ($v in 'FriendlyAppName', 'ApplicationCompany') {
        Remove-ItemProperty $mui -Name "$(Join-Path $dest $n).$v" -ErrorAction SilentlyContinue
    }
}

Localize-Link $startMenu $oldMenu $true
Localize-Link $desktopLnk $oldDesktop ([bool]$Desktop)
if ($Default) {
    $app = Join-Path $dest "bd-explorer-rf.exe"
    # back up whatever per-user folder verbs exist before overwriting them (once)
    $backup = Join-Path $dest "klasor-acma-yedek.reg"
    $open = (Get-ItemProperty "$classes\Folder\shell\open\command" -ErrorAction SilentlyContinue).'(default)'
    if ((Test-Path "$classes\Folder\shell") -and $open -notlike "*bd-explorer-rf*" -and -not (Test-Path $backup)) {
        reg.exe export "HKCU\Software\Classes\Folder\shell" $backup /y | Out-Null
        Write-Host "Your previous folder settings were backed up to $backup"
    }
    Set-Verb "$classes\Folder\shell\open\command" "`"$app`" `"%1`""
    Set-Verb "$classes\Folder\shell\explore\command" "`"$app`" `"%1`""
    Set-Verb "$winE\shell\opennewwindow\command" "`"$app`""
    Set-Verb "$recycleBin\command" "`"$app`" `"shell:RecycleBinFolder`""
    Set-Verb "$thisPc\command" "`"$app`" `"shell:MyComputerFolder`""
    # Windows' own archive handlers stay Explorer's (pointing them here merged "File Explorer"
    # and rustyfiles into one "Open with" entry); archives: Settings → Default apps → rustyfiles
    foreach ($k in $archiveKeys) {
        if ((Get-ItemProperty "$k\command" -ErrorAction SilentlyContinue).'(default)' -like "*bd-explorer-rf*") {
            Remove-Item $k -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    Write-Host "Folders and Win+E and the Recycle Bin and This PC now open in $product. To undo use Settings > Advanced."
}
# DirectLook was stopped for the copy: start it again (Space on the desktop and in Explorer
# needs it running; otherwise it only comes back at the next sign-in or rustyfiles launch)
$autostart = (Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -ErrorAction SilentlyContinue).BDExplorerRFDirectLook
if ($autostart -or ($running | Where-Object { $_.ProcessName -eq "bd-explorer-rf-directlook" })) {
    Start-Process -FilePath (Join-Path $dest "bd-explorer-rf-directlook.exe") -ArgumentList "--background"
    Write-Host "DirectLook was restarted."
}
Write-Host "Installed to $dest (bd-explorer-rf.exe and bd-explorer-rf-directlook.exe)."
Write-Host "Start it from the Start menu: BD Explorer. Press Space on a file for DirectLook."
