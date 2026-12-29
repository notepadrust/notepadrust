# Captures the running application's real UI on a Windows runner, driven
# entirely by mouse clicks: PrintWindow(PW_RENDERFULLCONTENT) pulls the
# window's own rendered surface into PNGs, and the menus - which respond
# to clicks - open every subsystem. The native File > Open dialog is the
# capture's centerpiece: it is the dialog the editor now presents, and it
# renders and closes here under click control alone.
#
#   powershell -ExecutionPolicy Bypass -File scripts\capture-app-visuals.ps1 -ExePath <exe> [-OutDir <dir>]
param(
    [Parameter(Mandatory)][string]$ExePath,
    [string]$OutDir = "visuals"
)
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot)

Add-Type -AssemblyName System.Drawing
Add-Type 'using System; using System.Runtime.InteropServices; public static class Shot {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint data, System.UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); }'
[void][Shot]::SetProcessDPIAware()

New-Item -ItemType Directory -Force $OutDir | Out-Null

function Save-WindowPng([IntPtr]$Handle, [string]$Path) {
    $r = New-Object Shot+RECT
    [void][Shot]::GetWindowRect($Handle, [ref]$r)
    $w = $r.R - $r.L; $h = $r.B - $r.T
    if ($w -le 0 -or $h -le 0) { throw "window rect is empty" }
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $dc = $g.GetHdc()
    [void][Shot]::PrintWindow($Handle, $dc, 2) # PW_RENDERFULLCONTENT
    $g.ReleaseHdc($dc)
    $g.Dispose()
    $bmp.Save((Join-Path $OutDir $Path), [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    Write-Host "saved $Path ($w x $h)"
}

function Wait-MainWindow($Process, [int]$Seconds = 30) {
    for ($i = 0; $i -lt $Seconds * 10 -and -not $Process.MainWindowHandle; $i++) {
        Start-Sleep -Milliseconds 100; $Process.Refresh()
    }
    if (-not $Process.MainWindowHandle) { throw "the application showed no window" }
    Start-Sleep -Milliseconds 1200 # first paint and the data behind it
    return $Process.MainWindowHandle
}

# Clicks at a client offset of the window's outer rect. The window is
# pinned topmost first, so the desktop's click lands on it whatever the
# runner's console is doing.
function Click-At([IntPtr]$Handle, [int]$ClientX, [int]$ClientY) {
    $r = New-Object Shot+RECT
    [void][Shot]::GetWindowRect($Handle, [ref]$r)
    [void][Shot]::SetCursorPos($r.L + $ClientX, $r.T + $ClientY)
    Start-Sleep -Milliseconds 150
    [void][Shot]::mouse_event(2, 0, 0, 0, [System.UIntPtr]::Zero)  # LEFTDOWN
    Start-Sleep -Milliseconds 60
    [void][Shot]::mouse_event(4, 0, 0, 0, [System.UIntPtr]::Zero)  # LEFTUP
    Start-Sleep -Milliseconds 600
}

function Pin-Topmost([IntPtr]$Handle) {
    $HWND_TOPMOST = [IntPtr](-1)
    $SWP_NOMOVE = 0x2; $SWP_NOSIZE = 0x1; $SWP_SHOWWINDOW = 0x40
    [void][Shot]::SetWindowPos($Handle, $HWND_TOPMOST, 0, 0, 0, 0, $SWP_NOMOVE -bor $SWP_NOSIZE -bor $SWP_SHOWWINDOW)
    Start-Sleep -Milliseconds 300
}

# Menu coordinates, client offsets at the default window size: the bar
# sits 46 px down, each label at its own x. A second click on the same
# label closes the menu again, which closes the tour.
function Open-Menu([IntPtr]$Handle, [int]$X) {
    Click-At $Handle $X 46
    Start-Sleep -Milliseconds 700
}

# ---- 1. fresh launch with an empty document ----
$p = Start-Process -FilePath $ExePath -PassThru
try {
    $hwnd = Wait-MainWindow $p
    Pin-Topmost $hwnd
    Save-WindowPng $hwnd "01-fresh-launch.png"

    # ---- 2. the File menu with its native-dialog entry ----
    Open-Menu $hwnd 24
    Save-WindowPng $hwnd "02-file-menu.png"

    # ---- 3. File > Open...: the platform's own open dialog ----
    Click-At $hwnd 33 104   # the Open... row of the opened menu
    Start-Sleep -Milliseconds 2500 # the dialog materializes in front
    $dlg = [Shot]::GetForegroundWindow()
    if ($dlg -eq $hwnd -or $dlg -eq [IntPtr]::Zero) { throw "the open dialog did not take the foreground" }
    Save-WindowPng $dlg "03-native-open-dialog.png"

    # ---- 4. close the dialog with its Cancel button, back to the editor ----
    $dr = New-Object Shot+RECT
    [void][Shot]::GetWindowRect($dlg, [ref]$dr)
    [void][Shot]::SetCursorPos($dr.R - 40, $dr.B - 20)
    Start-Sleep -Milliseconds 150
    [void][Shot]::mouse_event(2, 0, 0, 0, [System.UIntPtr]::Zero)
    Start-Sleep -Milliseconds 60
    [void][Shot]::mouse_event(4, 0, 0, 0, [System.UIntPtr]::Zero)
    Start-Sleep -Milliseconds 900
    Save-WindowPng $hwnd "04-back-to-editor.png"

    # ---- 5. the Edit menu ----
    Open-Menu $hwnd 64
    Save-WindowPng $hwnd "05-edit-menu.png"
    Open-Menu $hwnd 64      # close it again

    # ---- 6. the Search menu ----
    Open-Menu $hwnd 114
    Save-WindowPng $hwnd "06-search-menu.png"
    Open-Menu $hwnd 114

    # ---- 7. the View menu ----
    Open-Menu $hwnd 163
    Save-WindowPng $hwnd "07-view-menu.png"
    Open-Menu $hwnd 163

    # ---- 8. the Encoding menu ----
    Open-Menu $hwnd 209
    Save-WindowPng $hwnd "08-encoding-menu.png"
    Open-Menu $hwnd 209

    # ---- 9. the Language menu ----
    Open-Menu $hwnd 299
    Save-WindowPng $hwnd "09-language-menu.png"
    Open-Menu $hwnd 299

    # ---- 10. frames for the GIF: the File menu opening and closing ----
    for ($i = 0; $i -lt 20; $i++) {
        $name = "frame-{0:d2}.png" -f $i
        if ($i -eq 2)  { Click-At $hwnd 24 46 }   # open the File menu
        if ($i -eq 12) { Click-At $hwnd 24 46 }   # close it again
        Save-WindowPng $hwnd $name
        Start-Sleep -Milliseconds 200
    }
} finally {
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    Start-Sleep -Milliseconds 500
}

# ---- 11. command-line file opening: the file lands in a tab ----
$doc = Join-Path ([System.IO.Path]::GetTempPath()) "notepad-visual.txt"
Set-Content -Path $doc -Value "The quick brown fox jumps over the lazy dog.`r`nOpened from the command line."
$p2 = Start-Process -FilePath $ExePath -ArgumentList "`"$doc`"" -PassThru
try {
    $hwnd2 = Wait-MainWindow $p2
    Pin-Topmost $hwnd2
    Save-WindowPng $hwnd2 "10-opened-from-command-line.png"

    # ---- 12. the Git menu over an opened file ----
    Open-Menu $hwnd2 660
    Start-Sleep -Milliseconds 900
    Save-WindowPng $hwnd2 "11-git-menu.png"
    Open-Menu $hwnd2 660
} finally {
    if (-not $p2.HasExited) { Stop-Process -Id $p2.Id -Force }
}

Write-Host "VISUALS_DONE"
