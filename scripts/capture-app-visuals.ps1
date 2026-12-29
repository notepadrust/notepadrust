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
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern uint SendInput(uint n, INPUT[] inputs, int size);
    [DllImport("user32.dll")] public static extern short VkKeyScanW(char ch);
    [DllImport("user32.dll")] public static extern uint MapVirtualKeyW(uint vk, uint type);
    public struct INPUT { public uint type; public InputUnion u; }
    [StructLayout(LayoutKind.Explicit)] public struct InputUnion { [FieldOffset(0)] public KEYBDINPUT ki; [FieldOffset(0)] public long pad; }
    public struct KEYBDINPUT { public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr extra; } }'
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
# Types through SendInput with real scan codes. The framework resolves
# every keystroke from the event's scan code (a synthesized event without
# one produces no keystroke at all, which is why SendKeys typed nothing),
# so each character goes down as its scancode-carrying key pair.
$INPUT_SIZE = [System.Runtime.InteropServices.Marshal]::SizeOf([type][Shot+INPUT])
$KEYUP = 0x2; $SCAN = 0x8

function Send-Key([ushort]$vk, [ushort]$scan, [bool]$up) {
    $inp = New-Object Shot+INPUT
    $inp.type = 1  # INPUT_KEYBOARD
    $inp.u.ki.wVk = $vk
    $inp.u.ki.wScan = $scan
    $flags = $SCAN
    if ($up) { $flags = $flags -bor $KEYUP }
    $inp.u.ki.dwFlags = $flags
    $inputs = [Shot+INPUT[]]@($inp)
    [void][Shot]::SendInput(1, $inputs, $INPUT_SIZE)
}

function Type-Text([IntPtr]$Handle, [string]$Text) {
    foreach ($ch in $Text.ToCharArray()) {
        $scanned = [Shot]::VkKeyScanW($ch)
        $vk = [ushort]($scanned -band 0xFF)
        $shift = ($scanned -shr 8) -band 1
        $scan = [ushort][Shot]::MapVirtualKeyW($vk, 0)  # MAPVK_VK_TO_VSC
        if ($shift) { Send-Key 0xA0 0x2A $false }
        Send-Key $vk $scan $false
        Send-Key $vk $scan $true
        if ($shift) { Send-Key 0xA0 0x2A $true }
        Start-Sleep -Milliseconds 20
    }
    Start-Sleep -Milliseconds 400
}

function Press-Enter([IntPtr]$Handle) {
    Send-Key 0x0D 0x1C $false
    Send-Key 0x0D 0x1C $true
    Start-Sleep -Milliseconds 400
}

function Send-Chord([ushort]$vk, [ushort]$scan) {
    Send-Key 0x11 0x1D $false  # Ctrl down
    Send-Key $vk $scan $false
    Send-Key $vk $scan $true
    Send-Key 0x11 0x1D $true   # Ctrl up
    Start-Sleep -Milliseconds 500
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
    Send-Key 0x1B 0x01 $false
    Send-Key 0x1B 0x01 $true
    Start-Sleep -Milliseconds 400

    # ---- 4. the search interface ----
    Click-At $hwnd 520 400
    Send-Chord 0x46 0x21  # Ctrl+F
    Start-Sleep -Milliseconds 900
    Save-WindowPng $hwnd "04-find.png"
    Send-Key 0x1B 0x01 $false
    Send-Key 0x1B 0x01 $true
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
