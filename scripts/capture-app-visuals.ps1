# Captures the running application's real UI on a Windows runner: PNGs of
# each state and a GIF assembled from the frame sequence.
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
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }'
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

Add-Type -AssemblyName System.Windows.Forms

# ---- 1. fresh launch with an empty document ----
$p = Start-Process -FilePath $ExePath -PassThru
try {
    $hwnd = Wait-MainWindow $p
    [void][Shot]::SetForegroundWindow($hwnd)
    Start-Sleep -Milliseconds 500
    Save-WindowPng $hwnd "01-fresh-launch.png"

    # ---- 2. typing into the empty document ----
    Send "Hello from the visual capture."
    Send "{ENTER}"
    Send "Second line of the same document."
    Save-WindowPng $hwnd "02-typed.png"

    # ---- 3. the File menu ----
    Send "%f"
    Start-Sleep -Milliseconds 900
    Save-WindowPng $hwnd "03-file-menu.png"
    Send "{ESC}"
    Start-Sleep -Milliseconds 400

    # ---- 4. the search interface ----
    Send "^f"
    Start-Sleep -Milliseconds 900
    Save-WindowPng $hwnd "04-find.png"
    Send "{ESC}"
    Start-Sleep -Milliseconds 400

    # ---- frames for the GIF: type and watch the caret ----
    $frames = @()
    for ($i = 0; $i -lt 24; $i++) {
        $name = "frame-{0:d2}.png" -f $i
        if ($i -eq 6)  { Send "The GIF line." }
        if ($i -eq 14) { Send "{ENTER}" }
        if ($i -eq 18) { Send "^{END}" }
        Save-WindowPng $hwnd $name
        $frames += Join-Path $OutDir $name
        Start-Sleep -Milliseconds 180
    }

    # ---- assemble the GIF (ffmpeg is preinstalled on the runners) ----
    $gif = Join-Path $OutDir "notepad-demo.gif"
    $pattern = Join-Path $OutDir "frame-%02d.png"
    & ffmpeg -y -loglevel error -framerate 5 -i $pattern -loop 0 $gif
    if ($LASTEXITCODE) { Write-Warning "ffmpeg GIF assembly failed ($LASTEXITCODE); the PNG frames remain in $OutDir" }
    else { Write-Host "saved notepad-demo.gif" }

    # ---- clean the individual frames, keep the named states ----
    Get-ChildItem $OutDir -Filter "frame-*.png" | Remove-Item -Force
} finally {
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    Start-Sleep -Milliseconds 500
}

# ---- 6. command-line file opening: two files, two tabs ----
$doc = Join-Path ([System.IO.Path]::GetTempPath()) "notepad-visual.txt"
Set-Content -Path $doc -Value "The quick brown fox jumps over the lazy dog.`r`nOpened from the command line."
$p2 = Start-Process -FilePath $ExePath -ArgumentList "`"$doc`"" -PassThru
try {
    $hwnd2 = Wait-MainWindow $p2
    [void][Shot]::SetForegroundWindow($hwnd2)
    Save-WindowPng $hwnd2 "06-opened-from-command-line.png"
} finally {
    if (-not $p2.HasExited) { Stop-Process -Id $p2.Id -Force }
}

Write-Host "VISUALS_DONE"
