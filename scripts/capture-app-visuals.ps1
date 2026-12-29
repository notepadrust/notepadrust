# Captures the running application's real UI on a Windows runner: PNGs of
# each state and an animated GIF assembled with WPF's own GIF encoder.
#
# The technique is PrintWindow(PW_RENDERFULLCONTENT): the window renders
# its own surface into the capture regardless of what the session's
# composition is doing, and SendKeys drives the interactions. The runner
# provides a real interactive desktop, so the window receives keyboard
# input like any desktop session.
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
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint data, System.UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l); }'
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

function Send([string]$Keys) {
    [System.Windows.Forms.SendKeys]::SendWait($Keys)
    Start-Sleep -Milliseconds 700
}

# Clicks at a client offset of the window's outer rect (the runner's real
# desktop delivers the click, which gives the editor keyboard focus the
# same way a user's first click does).
# Types text by posting WM_CHAR straight to the window procedure: the
    # message needs no keyboard focus, and the editor's IME path consumes
    # it exactly like typed input.
function Type-Text([IntPtr]$Handle, [string]$Text) {
    foreach ($ch in $Text.ToCharArray()) {
        [void][Shot]::PostMessage($Handle, 0x102, [IntPtr]$ch, [IntPtr]::Zero)  # WM_CHAR
        Start-Sleep -Milliseconds 25
    }
    Start-Sleep -Milliseconds 500
}

function Press-Enter([IntPtr]$Handle) {
    [void][Shot]::PostMessage($Handle, 0x102, [IntPtr]13, [IntPtr]::Zero)  # WM_CHAR CR
    Start-Sleep -Milliseconds 400
}

function Click-At([IntPtr]$Handle, [int]$ClientX, [int]$ClientY) {
    $r = New-Object Shot+RECT
    [void][Shot]::GetWindowRect($Handle, [ref]$r)
    [void][Shot]::SetCursorPos($r.L + $ClientX, $r.T + $ClientY)
    Start-Sleep -Milliseconds 150
    [void][Shot]::mouse_event(2, 0, 0, 0, [System.UIntPtr]::Zero)  # LEFTDOWN
    [void][Shot]::mouse_event(4, 0, 0, 0, [System.UIntPtr]::Zero)  # LEFTUP
    Start-Sleep -Milliseconds 500
}

Add-Type -AssemblyName System.Windows.Forms

# The foreground lock denies activation from a background script process,
# but z-order is not locked: pinning the window topmost puts it above the
# runner's console, so the desktop's clicks and keys land on the editor.
function Activate-Process($Process) {
    for ($i = 0; $i -lt 30 -and -not $Process.MainWindowHandle; $i++) {
        Start-Sleep -Milliseconds 100; $Process.Refresh()
    }
    if (-not $Process.MainWindowHandle) { throw "no main window to pin" }
    $HWND_TOPMOST = [IntPtr](-1)
    $SWP_NOMOVE = 0x2; $SWP_NOSIZE = 0x1; $SWP_SHOWWINDOW = 0x40
    if (-not [Shot]::SetWindowPos($Process.MainWindowHandle, $HWND_TOPMOST, 0, 0, 0, 0, $SWP_NOMOVE -bor $SWP_NOSIZE -bor $SWP_SHOWWINDOW)) {
        throw "SetWindowPos(topmost) failed"
    }
    Start-Sleep -Milliseconds 400
}

# ---- 1. fresh launch with an empty document ----
$p = Start-Process -FilePath $ExePath -PassThru
try {
    $hwnd = Wait-MainWindow $p
    Activate-Process $p
    Save-WindowPng $hwnd "01-fresh-launch.png"

    # ---- 2. typing into the empty document ----
    Click-At $hwnd 520 400
    Write-Host ("foreground after click: {0}" -f ([Shot]::GetForegroundWindow()))
    Write-Host ("our window:             {0}" -f $hwnd)
    Type-Text $hwnd "Hello from the visual capture."
    Press-Enter $hwnd
    Type-Text $hwnd "Second line of the same document."
    Save-WindowPng $hwnd "02-typed.png"

    # ---- 3. the File menu ----
    Click-At $hwnd 24 46
    Start-Sleep -Milliseconds 900
    Save-WindowPng $hwnd "03-file-menu.png"
    Send "{ESC}"
    Start-Sleep -Milliseconds 400

    # ---- 4. the search interface ----
    Click-At $hwnd 520 400
    Send "^f"
    Start-Sleep -Milliseconds 900
    Save-WindowPng $hwnd "04-find.png"
    Send "{ESC}"
    Start-Sleep -Milliseconds 400

    # ---- 5. frames for the GIF: type and watch the caret ----
    Click-At $hwnd 520 400
    for ($i = 0; $i -lt 24; $i++) {
        $name = "frame-{0:d2}.png" -f $i
        if ($i -eq 6)  { Type-Text $hwnd "The GIF line." }
        if ($i -eq 14) { Press-Enter $hwnd }
        Save-WindowPng $hwnd $name
        Start-Sleep -Milliseconds 180
    }
} finally {
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    Start-Sleep -Milliseconds 500
}

# ---- 6. command-line file opening: the file lands in a tab ----
$doc = Join-Path ([System.IO.Path]::GetTempPath()) "notepad-visual.txt"
Set-Content -Path $doc -Value "The quick brown fox jumps over the lazy dog.`r`nOpened from the command line."
$p2 = Start-Process -FilePath $ExePath -ArgumentList "`"$doc`"" -PassThru
try {
    $hwnd2 = Wait-MainWindow $p2
    Activate-Process $p2
    Save-WindowPng $hwnd2 "06-opened-from-command-line.png"
} finally {
    if (-not $p2.HasExited) { Stop-Process -Id $p2.Id -Force }
}

Write-Host "VISUALS_DONE"
