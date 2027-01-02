# Prove the BD Explorer Details sort against real Windows Explorer in a disposable desktop session.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Target,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$FixtureBase = [IO.Path]::GetTempPath()
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,WindowsBase,System.Windows.Forms,System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class BDSortInput {
    [StructLayout(LayoutKind.Sequential)] public struct Point { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr hdc, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out Point p);
    [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
}
'@
[void][BDSortInput]::SetProcessDPIAware()
$exe = Join-Path $Target 'current\bd-explorer-rf.exe'
if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Missing installed BD Explorer executable: $exe" }
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$report = Join-Path $OutputDirectory 'sort-proof.json'
$fixture = Join-Path $FixtureBase ('bd-sort-' + [guid]::NewGuid().ToString('N'))
$rootA = Join-Path $fixture 'BD-sort-A'
$rootB = Join-Path $fixture 'BD-sort-B'
$labels = @('Name', 'Date modified', 'Type', 'Size')
$korean = [string][char]0xD55C + [char]0xAE00
$fixtureRows = @(
    @('Dir2', 0, 5), @('Dir10', 0, 1), @($korean, 0, 2),
    @('A.zip', 3, 3), @('A (2).zip', 3, 3), @('file2.txt', 8, 6),
    @('file10.txt', 9, 4), @('alpha.rtf', 14, 0), @('other.bin', 12, 7)
)
$rows = @($fixtureRows | ForEach-Object { $_[0] })
# Explorer's account may hide known extensions. Decode only this fixture's unique labels back to
# actual filenames, without changing that account's preferences. BD itself must expose full names.
$nativeNames = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
foreach ($row in $fixtureRows) {
    $canonical = [string]$row[0]
    $aliases = @($canonical)
    if ($row[1] -gt 0) { $aliases += [IO.Path]::GetFileNameWithoutExtension($canonical) }
    foreach ($alias in $aliases) {
        if ($nativeNames.ContainsKey($alias) -and $nativeNames[$alias] -cne $canonical) {
            throw "Ambiguous native fixture label: $alias"
        }
        $nativeNames[$alias] = $canonical
    }
}
$proof = [ordered]@{ pass = $false; native = [ordered]@{}; bd = [ordered]@{} }
$native = $null
$script:nativeWindow = [IntPtr]::Zero
$script:lastWindow = [IntPtr]::Zero
$script:phase = 'prepare fixture'
$script:lastNativeRows = @()
$script:app = $null
$previousConfig = $env:BD_EXPLORER_RF_CONFIG_DIR
$previousMulti = $env:RUSTYFILES_MULTI_INSTANCE

function Stale-UIA($Record) {
    $Record.FullyQualifiedErrorId -match 'ElementNotAvailableException' -or
        $Record.Exception.GetBaseException() -is [Windows.Automation.ElementNotAvailableException]
}

function Wait-Value([string]$Description, [scriptblock]$Read, [int]$Milliseconds = 9000) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { $value = & $Read } catch {
            if (!(Stale-UIA $_)) { throw }
            $value = $null
        }
        if ($null -ne $value -and @($value).Count -gt 0) { return $value }
        Start-Sleep -Milliseconds 90
    } while ($sw.ElapsedMilliseconds -lt $Milliseconds)
    throw "Timed out: $Description"
}

function Get-Elements([IntPtr]$Window) {
    $root = [Windows.Automation.AutomationElement]::FromHandle($Window)
    $root.FindAll([Windows.Automation.TreeScope]::Descendants, [Windows.Automation.Condition]::TrueCondition)
}

function Get-Rows([IntPtr]$Window) {
    $script:lastWindow = $Window
    $isNative = $Window -eq $script:nativeWindow
    try {
        $visible = @(Get-Elements $Window | Where-Object {
            $item = $_.Current
            !$item.IsOffscreen -and $item.ControlType -in @([Windows.Automation.ControlType]::ListItem, [Windows.Automation.ControlType]::DataItem)
        } | Where-Object {
            if ($isNative) { $nativeNames.ContainsKey([string]$_.Current.Name) } else { $rows -ccontains $_.Current.Name }
        } | Sort-Object { $_.Current.BoundingRectangle.Y } | ForEach-Object {
            $display = [string]$_.Current.Name
            [pscustomobject]@{ display = $display; name = if ($isNative) { $nativeNames[$display] } else { $display } }
        })
        if ($isNative) { $script:lastNativeRows = $visible }
        @($visible | ForEach-Object name)
    } catch {
        # Sorting can briefly replace the exposed accessibility rows; the polling gate retries.
        if (!(Stale-UIA $_)) { throw }
    }
}

function Complete-Rows([string[]]$Seen) {
    $Seen.Count -eq $rows.Count -and @($Seen | Sort-Object -Unique).Count -eq $rows.Count
}

function Get-Order([IntPtr]$Window) {
    @(Wait-Value 'all unique fixture rows are visible' {
        $seen = @(Get-Rows $Window)
        if (Complete-Rows $seen) { $seen }
    })
}

function Assert-Order([IntPtr]$Window, [string[]]$Expected, [string]$Phase) {
    $script:phase = $Phase
    $sw = [Diagnostics.Stopwatch]::StartNew()
    do {
        $actual = @(Get-Rows $Window)
        if (($actual -join '|') -ceq ($Expected -join '|')) {
            $proof.bd[$Phase] = $actual
            return
        }
        Start-Sleep -Milliseconds 90
    } while ($sw.ElapsedMilliseconds -lt 5500)
    throw "$Phase disagrees with Explorer. Expected [$($Expected -join ', ')], got [$($actual -join ', ')]."
}

function Save-FailureEvidence {
    $proof.failure_phase = $script:phase
    $proof.native_row_labels = $script:lastNativeRows
    if ($script:lastWindow -eq [IntPtr]::Zero) { return }
    try {
        $tree = @(Get-Elements $script:lastWindow | Select-Object -First 350 | ForEach-Object {
            $item = $_.Current
            [pscustomobject]@{ name = $item.Name; role = $item.ControlType.ProgrammaticName; class = $item.ClassName
                bbox = $item.BoundingRectangle.ToString(); offscreen = $item.IsOffscreen }
        })
        $tree | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $OutputDirectory 'sort-failure-uia.json') -Encoding UTF8
    } catch { $proof.uia_diagnostic_error = $_.Exception.Message }
    try {
        # Capture only the fixture window, not anybody else's desktop. PrintWindow keeps this safe
        # if the failure left another application in front of the test.
        $rect = New-Object BDSortInput+Rect
        if ([BDSortInput]::GetWindowRect($script:lastWindow, [ref]$rect) -and $rect.R -gt $rect.L -and $rect.B -gt $rect.T) {
            $bitmap = New-Object Drawing.Bitmap ($rect.R-$rect.L),($rect.B-$rect.T)
            $graphics = [Drawing.Graphics]::FromImage($bitmap)
            try {
                if ([BDSortInput]::GetForegroundWindow() -eq $script:lastWindow) {
                    $graphics.CopyFromScreen($rect.L, $rect.T, 0, 0, $bitmap.Size)
                } else {
                    $dc = $graphics.GetHdc()
                    try { [void][BDSortInput]::PrintWindow($script:lastWindow, $dc, 2) } finally { $graphics.ReleaseHdc($dc) }
                }
                $bitmap.Save((Join-Path $OutputDirectory 'sort-failure.png'), [Drawing.Imaging.ImageFormat]::Png)
            } finally { $graphics.Dispose(); $bitmap.Dispose() }
        }
    } catch { $proof.screenshot_diagnostic_error = $_.Exception.Message }
}

function Focus-App([IntPtr]$Window) {
    [void][BDSortInput]::SetForegroundWindow($Window)
    if ([BDSortInput]::GetForegroundWindow() -ne $Window) {
        [BDSortInput]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)
        [BDSortInput]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
        [void][BDSortInput]::SetForegroundWindow($Window)
    }
    if ([BDSortInput]::GetForegroundWindow() -ne $Window) { throw 'The test window did not get foreground focus' }
}

function Press-Header([IntPtr]$Window, $Header, [bool]$Native) {
    $invoke = $null
    if ($Header.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern, [ref]$invoke)) {
        $invoke.Invoke()
        return
    }
    if ($Native) { throw 'Native Explorer header does not expose Invoke' }
    Focus-App $Window
    $box = $Header.Current.BoundingRectangle
    if ($box.IsEmpty -or $box.Width -lt 10 -or $box.Height -lt 5) { throw 'Invalid BD Explorer header bounds' }
    # GPUI's header accessibility bounds can extend past the clipped list into the preview pane.
    # Click only the visible column area, away from resize handles; never send a click outside it.
    $list = Wait-Value 'BD Explorer file list' {
        Get-Elements $Window | Where-Object {
            $_.Current.Name -ceq 'File list' -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::List
        } | Select-Object -First 1
    }
    $listBox = $list.Current.BoundingRectangle
    $screen = [Windows.Forms.Screen]::FromHandle($Window).WorkingArea
    $left = [Math]::Max([Math]::Max($box.Left + 3, $listBox.Left + 3), $screen.Left + 2)
    $right = [Math]::Min([Math]::Min($box.Right - 3, $listBox.Right - 3), $screen.Right - 2)
    $y = $box.Y + $box.Height / 2
    if ($right - $left -lt 8 -or $y -lt $screen.Top -or $y -ge $screen.Bottom) {
        throw "BD Explorer header not visibly clickable: $($Header.Current.Name), header=$box, file list=$listBox, screen=$screen"
    }
    $prior = New-Object BDSortInput+Point
    [void][BDSortInput]::GetCursorPos([ref]$prior)
    try {
        [void][BDSortInput]::SetCursorPos([int](($left + $right) / 2), [int]$y)
        [BDSortInput]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
        [BDSortInput]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
    } finally {
        [void][BDSortInput]::SetCursorPos($prior.X, $prior.Y)
    }
}

function Click-BD([IntPtr]$Window, [string]$Label) {
    $script:lastWindow = $Window
    $script:phase = "BD header: $Label"
    $header = Wait-Value "BD Explorer $Label header" {
        Get-Elements $Window | Where-Object {
            $_.Current.Name -ceq $Label -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::DataItem
        } | Select-Object -First 1
    }
    Press-Header $Window $header $false
}

function Wait-Tab([IntPtr]$Window, [string]$Folder) {
    $name = Split-Path -Leaf $Folder
    [void](Wait-Value "folder tab $name" {
        Get-Elements $Window | Where-Object {
            $_.Current.ControlType -eq [Windows.Automation.ControlType]::TabItem -and $_.Current.Name -ceq $name
        } | Select-Object -First 1
    })
}

function Start-BD([string]$Folder) {
    $script:phase = "BD launch: $(Split-Path -Leaf $Folder)"
    $script:lastWindow = [IntPtr]::Zero
    $script:app = Start-Process -FilePath $exe -ArgumentList ('"{0}"' -f $Folder) -PassThru
    $handle = Wait-Value 'BD Explorer window' {
        $script:app.Refresh()
        if ($script:app.HasExited) { throw "BD Explorer ended with exit code $($script:app.ExitCode)" }
        if ($script:app.MainWindowHandle -ne 0) { $script:app.MainWindowHandle }
    } 17000
    $script:lastWindow = $handle
    [void][BDSortInput]::ShowWindow($handle, 3)
    Wait-Tab $handle $Folder
    $handle
}

function Go-Folder([IntPtr]$Window, [string]$Folder) {
    $script:phase = "BD navigate: $(Split-Path -Leaf $Folder)"
    Focus-App $Window
    [System.Windows.Forms.SendKeys]::SendWait('^l')
    Start-Sleep -Milliseconds 100
    [System.Windows.Forms.SendKeys]::SendWait(($Folder -replace '([+^%~(){}\[\]])', '{$1}'))
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    Wait-Tab $Window $Folder
    [void](Get-Order $Window)
}

function Stop-BD {
    $script:phase = 'BD normal exit'
    if (!$script:app.CloseMainWindow() -or !$script:app.WaitForExit(9000)) {
        throw 'BD Explorer did not exit normally from the test window'
    }
    $script:app = $null
}

try {
    foreach ($folder in $rootA, $rootB) {
        [void][IO.Directory]::CreateDirectory($folder)
        foreach ($row in $fixtureRows) {
            $path = Join-Path $folder $row[0]
            $date = [datetime]::new(2025, 1, 1, 0, 0, [int]$row[2], [DateTimeKind]::Utc)
            if ($row[1] -eq 0) {
                [void][IO.Directory]::CreateDirectory($path)
                [IO.Directory]::SetLastWriteTimeUtc($path, $date)
            } else {
                [IO.File]::WriteAllBytes($path, [byte[]]::new($row[1]))
                [IO.File]::SetLastWriteTimeUtc($path, $date)
            }
        }
    }
    $script:phase = 'native Explorer launch'
    $shell = New-Object -ComObject Shell.Application
    $existing = @($shell.Windows() | ForEach-Object { $_.HWND })
    Start-Process explorer.exe ('/n,"{0}"' -f $rootA)
    $url = ([uri]$rootA).AbsoluteUri
    $native = Wait-Value 'new Windows Explorer fixture window' {
        $shell.Windows() | Where-Object {
            $_.LocationURL -eq $url -and $_.HWND -notin $existing -and $_.FullName -match '\\explorer\.exe$'
        } | Select-Object -First 1
    }
    $native.Document.CurrentViewMode = 4
    $nw = [IntPtr]$native.HWND
    $script:nativeWindow = $nw
    $script:lastWindow = $nw
    $script:phase = 'native Explorer initial Details rows'
    [void][BDSortInput]::ShowWindow($nw, 3)
    [void](Wait-Value 'initial native Details headers' {
        $heads = @(Get-Elements $nw | Where-Object { $_.Current.ClassName -eq 'UIColumnHeader' })
        if ($heads.Count -ge $labels.Count) { $heads }
    })
    $proof.native['initial'] = @(Get-Order $nw)
    $proof.native_row_labels = $script:lastNativeRows
    $expectedInitial = @('Dir2', 'Dir10', $korean, 'A (2).zip', 'A.zip', 'alpha.rtf', 'file2.txt', 'file10.txt', 'other.bin')
    if (($proof.native['initial'] -join '|') -cne ($expectedInitial -join '|')) {
        throw "Native fixture not in initial name-ascending order: [$($proof.native['initial'] -join ', ')]"
    }
    for ($i = 0; $i -lt $labels.Count; $i++) {
        for ($j = 1; $j -le 2; $j++) {
            $script:phase = "native $($labels[$i]) click $j"
            # Obtain the header after reading the prior view; an old UIA object can go stale.
            $prior = @(Get-Order $nw) -join '|'
            $headers = @(Wait-Value 'native Details column headers' {
                $result = @(Get-Elements $nw | Where-Object { $_.Current.ClassName -eq 'UIColumnHeader' } |
                    Sort-Object { $_.Current.BoundingRectangle.X })
                if ($result.Count -ge $labels.Count) { $result }
            })
            Press-Header $nw $headers[$i] $true
            $proof.native["$i,$j"] = @(Wait-Value "native $($labels[$i]) click $j" {
                $result = @(Get-Rows $nw)
                if ((Complete-Rows $result) -and ($result -join '|') -cne $prior) { $result }
            })
            Start-Sleep -Milliseconds 200
        }
    }
    $native.Quit()
    $native = $null
    $script:nativeWindow = [IntPtr]::Zero
    $script:lastWindow = [IntPtr]::Zero

    foreach ($sync in 'false','true') {
        $env:BD_EXPLORER_RF_CONFIG_DIR = Join-Path $fixture "profile-$sync"
        $env:RUSTYFILES_MULTI_INSTANCE = '1'
        [void][IO.Directory]::CreateDirectory($env:BD_EXPLORER_RF_CONFIG_DIR)
        @"
language = "en"
default_view = "details"
default_group = "none"
show_extensions = true
preview_open = false
run_in_background = false
sync_layout = $sync
"@ | Set-Content -LiteralPath (Join-Path $env:BD_EXPLORER_RF_CONFIG_DIR 'settings.toml') -Encoding UTF8
        $w = Start-BD $rootA
        Assert-Order $w $proof.native.initial "$sync/A/initial"
        if ($sync -eq 'false') {
            for ($i = 0; $i -lt $labels.Count; $i++) {
                for ($j = 1; $j -le 2; $j++) {
                    Click-BD $w $labels[$i]
                    Assert-Order $w $proof.native["$i,$j"] "$sync/A/$($labels[$i])/$j"
                }
            }
        }
        Click-BD $w 'Date modified'
        Assert-Order $w $proof.native['1,1'] "$sync/A/date-saved"
        Go-Folder $w $rootB
        Assert-Order $w $proof.native.initial "$sync/B/independent-default"
        Click-BD $w 'Name'
        Assert-Order $w $proof.native['0,1'] "$sync/B/name-saved"
        Focus-App $w
        [System.Windows.Forms.SendKeys]::SendWait('%{LEFT}')
        Wait-Tab $w $rootA
        Assert-Order $w $proof.native['1,1'] "$sync/A/back"
        Focus-App $w
        [System.Windows.Forms.SendKeys]::SendWait('%{RIGHT}')
        Wait-Tab $w $rootB
        Assert-Order $w $proof.native['0,1'] "$sync/B/forward"
        Stop-BD
        $w = Start-BD $rootA
        Assert-Order $w $proof.native['1,1'] "$sync/A/restart"
        Go-Folder $w $rootB
        Assert-Order $w $proof.native['0,1'] "$sync/B/restart"
        Stop-BD
    }
    $proof.pass = $true
} catch {
    $proof.error = $_.Exception.Message
    Save-FailureEvidence
    throw
} finally {
    $proof | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $report -Encoding UTF8
    if ($native) { try { $native.Quit() } catch {} }
    if ($script:app -and !$script:app.HasExited) {
        Stop-Process -Id $script:app.Id -ErrorAction SilentlyContinue
        [void]$script:app.WaitForExit(3000)
    }
    $env:BD_EXPLORER_RF_CONFIG_DIR = $previousConfig
    $env:RUSTYFILES_MULTI_INSTANCE = $previousMulti
    if ([IO.Directory]::Exists($fixture)) { Remove-Item -LiteralPath $fixture -Recurse -Force -ErrorAction SilentlyContinue }
}
