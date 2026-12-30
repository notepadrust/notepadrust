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
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SetWindowText(IntPtr h, string s);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    public delegate bool EnumProc(IntPtr h, IntPtr l); }'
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

# ---- 1. fresh launch with an empty document ----
$p = Start-Process -FilePath $ExePath -PassThru
try {
    $hwnd = Wait-MainWindow $p
    Pin-Topmost $hwnd
    Save-WindowPng $hwnd "01-fresh-launch.png"

    # ---- 2. "typing" through the clipboard and the Edit menu's Paste ----
    Set-Clipboard -Value "Hello from the clipboard paste test."
    Click-At $hwnd 520 400
    Open-Menu $hwnd 64       # Edit
    Save-WindowPng $hwnd "02-edit-menu.png"
    Click-At $hwnd 90 187    # the Paste row
    Start-Sleep -Milliseconds 900
    Set-Clipboard -Value "Second line pasted the same way."
    Click-At $hwnd 520 400
    Open-Menu $hwnd 64
    Click-At $hwnd 90 187
    Start-Sleep -Milliseconds 900
    Save-WindowPng $hwnd "03-pasted-text.png"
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
    # the restart starts clean: paste the document again
    Set-Clipboard -Value "Hello from the clipboard paste test."
    Click-At $hwnd 520 400
    Open-Menu $hwnd 64
    Click-At $hwnd 90 187
    Start-Sleep -Milliseconds 900
    Set-Clipboard -Value "Second line pasted the same way."
    Click-At $hwnd 520 400
    Open-Menu $hwnd 64
    Click-At $hwnd 90 187
    Start-Sleep -Milliseconds 900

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
    [void][Shot]::SetWindowText($script:edit, $saveAs)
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
    if ($body -match 'clipboard paste test') { Write-Host "DISK VERIFICATION: content matches" }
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
