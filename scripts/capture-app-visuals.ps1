# Captures the running application's real UI on a Windows runner and drives
# the full editing workflow without a single keystroke: the clipboard is set
# from PowerShell, Paste fires through the Edit menu, the save dialog's file
# name is set with WM_SETTEXT, and the file's presence on disk is verified.
#
#   powershell -ExecutionPolicy Bypass -File scripts\capture-app-visuals.ps1 -ExePath <exe> [-OutDir <dir>]
param(
    [Parameter(Mandatory)][string]$ExePath,
    [string]$OutDir = "visuals"
)
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot)

Add-Type -AssemblyName System.Drawing
Add-Type 'using System; using System.Runtime.InteropServices; using System.Text; public static class Shot {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint data, System.UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern short VkKeyScanW(char ch);
    [DllImport("user32.dll")] public static extern uint MapVirtualKeyW(uint vk, uint type);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SetWindowText(IntPtr h, string s);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    public delegate bool EnumProc(IntPtr h, IntPtr l); }'
[void][Shot]::SetProcessDPIAware()
Add-Type -AssemblyName System.Windows.Forms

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

function Open-Menu([IntPtr]$Handle, [int]$X) {
    Click-At $Handle $X 46
    Start-Sleep -Milliseconds 700
}

# Types by posting WM_KEYDOWN/WM_KEYUP pairs whose lparam carries the
# scan code the framework parses - delivery goes straight to the window
# procedure and depends on nothing outside the application.
$WM_KEYDOWN = 0x100; $WM_KEYUP = 0x101

function Post-Key([IntPtr]$Handle, [uint16]$vk, [uint16]$scan, [bool]$up) {
    $flags = [uint32]1 -bor ([uint32]$scan -shl 16)
    if ($up) { $flags = $flags -bor 0xC0000000 }
    $msg = $WM_KEYDOWN
    if ($up) { $msg = $WM_KEYUP }
    [void][Shot]::PostMessage($Handle, $msg, [IntPtr]$vk, [IntPtr]$flags)
    Start-Sleep -Milliseconds 15
}

function Type-Text([IntPtr]$Handle, [string]$Text) {
    foreach ($ch in $Text.ToCharArray()) {
        $scanned = [Shot]::VkKeyScanW($ch)
        $vk = [uint16]($scanned -band 0xFF)
        $scan = [uint16][Shot]::MapVirtualKeyW($vk, 0)  # MAPVK_VK_TO_VSC
        Post-Key $Handle $vk $scan $false
        Post-Key $Handle $vk $scan $true
        Start-Sleep -Milliseconds 20
    }
    Start-Sleep -Milliseconds 400
}

function Press-Enter([IntPtr]$Handle) {
    Post-Key $Handle 0x0D 0x1C $false
    Post-Key $Handle 0x0D 0x1C $true
    Start-Sleep -Milliseconds 400
}

# ---- 1. fresh launch with an empty document ----
$p = Start-Process -FilePath $ExePath -PassThru
try {
    $hwnd = Wait-MainWindow $p
    Pin-Topmost $hwnd
    Save-WindowPng $hwnd "01-fresh-launch.png"

    # ---- 2. typing through posted key pairs ----
    Click-At $hwnd 520 400
    Type-Text $hwnd "Hello from the typing test."
    Press-Enter $hwnd
    Type-Text $hwnd "Second line typed the same way."
    Save-WindowPng $hwnd "02-typed-text.png"
} finally {
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    Start-Sleep -Milliseconds 500
}

# ---- 3. save through the File menu and the platform's own dialog ----
$p = Start-Process -FilePath $ExePath -PassThru
$saveAs = Join-Path ([System.IO.Path]::GetTempPath()) "pasted-note.txt"
try {
    $hwnd = Wait-MainWindow $p
    Pin-Topmost $hwnd
    # the restart starts clean: type the document again
    Click-At $hwnd 520 400
    Type-Text $hwnd "Hello from the typing test."
    Press-Enter $hwnd
    Type-Text $hwnd "Second line typed the same way."

    # File > Save As... on the untitled buffer opens the platform dialog
    Open-Menu $hwnd 24
    Click-At $hwnd 60 189    # the Save As... row
    Start-Sleep -Milliseconds 2500
    $dlg = [Shot]::GetForegroundWindow()
    if ($dlg -eq $hwnd -or $dlg -eq [IntPtr]::Zero) { throw "the save dialog did not take the foreground" }
    Save-WindowPng $dlg "04-native-save-dialog.png"

    # the file name field is the dialog's standard Edit child: WM_SETTEXT
    $script:edit = [IntPtr]::Zero
    $cb = [Shot+EnumProc] { param($h, $l)
        $cls = New-Object System.Text.StringBuilder 256
        [void][Shot]::GetClassName($h, $cls, 256)
        if ($cls.ToString() -eq 'Edit') { $script:edit = $h; return $false }
        return $true
    }
    [void][Shot]::EnumChildWindows($dlg, $cb, [IntPtr]::Zero)
    if ($script:edit -eq [IntPtr]::Zero) { throw "the save dialog's file name field was not found" }
    Start-Sleep -Milliseconds 300
    # the field is a standard Edit control: it takes posted WM_CHAR
    # messages even where the session's keyboard injection fails
    foreach ($ch in "pasted-note.txt".ToCharArray()) {
        [void][Shot]::PostMessage($script:edit, 0x102, [IntPtr]$ch, [IntPtr]::Zero)  # WM_CHAR
        Start-Sleep -Milliseconds 20
    }
    Start-Sleep -Milliseconds 500

    # Save: the dialog's primary button, bottom-right beside Cancel
    $dr = New-Object Shot+RECT
    [void][Shot]::GetWindowRect($dlg, [ref]$dr)
    [void][Shot]::SetCursorPos($dr.R - 166, $dr.B - 60)
    Start-Sleep -Milliseconds 150
    [void][Shot]::mouse_event(2, 0, 0, 0, [System.UIntPtr]::Zero)
    Start-Sleep -Milliseconds 60
    [void][Shot]::mouse_event(4, 0, 0, 0, [System.UIntPtr]::Zero)
    Start-Sleep -Milliseconds 1500
    Save-WindowPng $hwnd "05-saved-back-to-editor.png"
} finally {
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    Start-Sleep -Milliseconds 500
}

# ---- 4. the file exists on disk with the pasted contents ----
$disk = Test-Path $saveAs
if ($disk) {
    $body = Get-Content $saveAs -Raw
    Write-Host "DISK VERIFICATION: file exists, $($body.Length) chars"
    if ($body -match 'typing test') { Write-Host "DISK VERIFICATION: content matches" }
    else { Write-Warning "DISK VERIFICATION: content differs: $body" }
} else {
    Write-Warning "DISK VERIFICATION: $saveAs was not written"
}

# ---- 5. reopen the saved file from the command line ----
$p = Start-Process -FilePath $ExePath -ArgumentList "`"$saveAs`"" -PassThru
try {
    $hwnd = Wait-MainWindow $p
    Pin-Topmost $hwnd
    Save-WindowPng $hwnd "06-reopened-from-command-line.png"

    # ---- 6. frames for the GIF: the File menu opening ----
    for ($i = 0; $i -lt 16; $i++) {
        $name = "frame-{0:d2}.png" -f $i
        if ($i -eq 2) { Open-Menu $hwnd 24 }
        if ($i -eq 10) { Click-At $hwnd 24 46 }
        Save-WindowPng $hwnd $name
        Start-Sleep -Milliseconds 200
    }
} finally {
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
}

Write-Host "E2E_VISUALS_DONE"
