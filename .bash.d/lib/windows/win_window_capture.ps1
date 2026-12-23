param(
    [string]$TitleGlobBase64,
    [switch]$List,
    [long]$Hwnd = 0,
    [string]$OutputPath
)
# Lists visible top-level windows whose title matches a glob, or captures one window to a PNG.
#   -TitleGlobBase64  UTF-8 title glob (PowerShell -like), base64-encoded so no text is parsed as script
#   -List             Print matches and screen bounds (no capture)
#   -Hwnd/-OutputPath Capture that window to the PNG with PrintWindow
# List output:    window<TAB>hwnd<TAB>title<TAB>left,top,right,bottom<TAB>normal|minimised, then screen<TAB>left,top,right,bottom
# Capture output: captured<TAB>path<TAB>width<TAB>height<TAB>black (1 if every sampled pixel is black)
# Exit codes: 0 ok, 2 window not found or empty bounds, 3 window minimised
$PW_RENDERFULLCONTENT = 2
$SM_XVIRTUALSCREEN = 76
$SM_YVIRTUALSCREEN = 77
$SM_CXVIRTUALSCREEN = 78
$SM_CYVIRTUALSCREEN = 79
$BLACK_SAMPLE_GRID = 24
$EXIT_NOT_FOUND = 2
$EXIT_MINIMISED = 3
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class WinCapture {
    public delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc proc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);
    [DllImport("user32.dll")] public static extern int GetWindowTextLength(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr hdc, uint flags);
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int index);
    public static List<IntPtr> Visible() {
        var found = new List<IntPtr>();
        EnumWindows(delegate(IntPtr h, IntPtr l) { if (IsWindowVisible(h)) found.Add(h); return true; }, IntPtr.Zero);
        return found;
    }
    public static string Title(IntPtr hwnd) {
        int length = GetWindowTextLength(hwnd);
        if (length <= 0) return "";
        var text = new StringBuilder(length + 1);
        GetWindowText(hwnd, text, text.Capacity);
        return text.ToString();
    }
}
"@

[void][WinCapture]::SetProcessDPIAware()

function Format-Rect($rect) { "{0},{1},{2},{3}" -f $rect.Left, $rect.Top, $rect.Right, $rect.Bottom }

if ($List) {
    $glob = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($TitleGlobBase64))
    foreach ($handle in [WinCapture]::Visible()) {
        $title = [WinCapture]::Title($handle)
        if ($title -eq "" -or $title -notlike $glob) { continue }
        $rect = New-Object WinCapture+RECT
        [void][WinCapture]::GetWindowRect($handle, [ref]$rect)
        $state = if ([WinCapture]::IsIconic($handle)) { "minimised" } else { "normal" }
        $clean = $title -replace "[\r\n\t]", " "
        "window`t{0}`t{1}`t{2}`t{3}" -f $handle.ToInt64(), $clean, (Format-Rect $rect), $state
    }
    $left = [WinCapture]::GetSystemMetrics($SM_XVIRTUALSCREEN)
    $top = [WinCapture]::GetSystemMetrics($SM_YVIRTUALSCREEN)
    "screen`t{0},{1},{2},{3}" -f $left, $top, ($left + [WinCapture]::GetSystemMetrics($SM_CXVIRTUALSCREEN)), ($top + [WinCapture]::GetSystemMetrics($SM_CYVIRTUALSCREEN))
    exit 0
}

$target = [IntPtr]$Hwnd
if (-not [WinCapture]::IsWindow($target)) { [Console]::Error.WriteLine("Window $Hwnd no longer exists."); exit $EXIT_NOT_FOUND }
if ([WinCapture]::IsIconic($target)) { [Console]::Error.WriteLine("Window is minimised."); exit $EXIT_MINIMISED }
$rect = New-Object WinCapture+RECT
[void][WinCapture]::GetWindowRect($target, [ref]$rect)
$width = $rect.Right - $rect.Left
$height = $rect.Bottom - $rect.Top
if ($width -le 0 -or $height -le 0) { [Console]::Error.WriteLine("Window has empty bounds."); exit $EXIT_NOT_FOUND }

$bitmap = New-Object System.Drawing.Bitmap $width, $height
$graphics = [System.Drawing.Graphics]::FromImage($bitmap)
try {
    $hdc = $graphics.GetHdc()
    try { [void][WinCapture]::PrintWindow($target, $hdc, $PW_RENDERFULLCONTENT) } finally { $graphics.ReleaseHdc($hdc) }
    $black = 1
    for ($row = 0; $row -lt $BLACK_SAMPLE_GRID -and $black -eq 1; $row++) {
        for ($col = 0; $col -lt $BLACK_SAMPLE_GRID; $col++) {
            $pixel = $bitmap.GetPixel([int]($col * ($width - 1) / ($BLACK_SAMPLE_GRID - 1)), [int]($row * ($height - 1) / ($BLACK_SAMPLE_GRID - 1)))
            if ($pixel.R -ne 0 -or $pixel.G -ne 0 -or $pixel.B -ne 0) { $black = 0; break }
        }
    }
    $bitmap.Save($OutputPath, [System.Drawing.Imaging.ImageFormat]::Png)
    "captured`t{0}`t{1}`t{2}`t{3}" -f $OutputPath, $width, $height, $black
} finally {
    $graphics.Dispose()
    $bitmap.Dispose()
}
