<#
.SYNOPSIS
    Downloads an anime wallpaper and sets it as the current user's desktop background.

.DESCRIPTION
    Downloads the image to a persistent folder (%LOCALAPPDATA%\Wallpapers), then applies it
    via the Win32 SystemParametersInfo API (SPI_SETDESKWALLPAPER), with a registry + rundll32
    fallback. Works without Administrator rights for the current user.

.PARAMETER Url
    Direct image URL. Defaults to the Kitagawa Marin 4K wallpaper.

.PARAMETER Path
    Where to save the image. Defaults to %LOCALAPPDATA%\Wallpapers\waifu-4k.jpg

.PARAMETER Style
    Wallpaper fit style: Fill, Fit, Stretch, Tile, Center, Span.
    Defaults to Fill.

.EXAMPLE
    .\Set-WaifuWallpaper.ps1

.EXAMPLE
    .\Set-WaifuWallpaper.ps1 -Url "https://example.com/image.jpg" -Style Center
#>
[CmdletBinding()]
param(
    [string]$Url = 'https://w.wallhaven.cc/full/j3/wallhaven-j3mmdw.jpg',
    [string]$Path = (Join-Path $env:LOCALAPPDATA 'Wallpapers\waifu-4k.jpg'),
    [ValidateSet('Fill', 'Fit', 'Stretch', 'Tile', 'Center', 'Span')]
    [string]$Style = 'Fill'
)

$ErrorActionPreference = 'Stop'

# --- Download -------------------------------------------------------------
$dir = Split-Path -Parent $Path
if (-not (Test-Path $dir)) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
}

Write-Host "Downloading wallpaper..." -ForegroundColor Cyan
try {
    Invoke-WebRequest -Uri $Url -OutFile $Path -UseBasicParsing
} catch {
    throw "Download failed: $($_.Exception.Message)"
}

if (-not (Test-Path $Path) -or (Get-Item $Path).Length -lt 1024) {
    throw "Downloaded file is missing or too small: $Path"
}

$sizeKB = [math]::Round((Get-Item $Path).Length / 1KB, 1)
Write-Host "Saved to $Path ($sizeKB KB)" -ForegroundColor Green

# --- Wallpaper style (registry) -------------------------------------------
# WallpaperStyle / TileWallpaper mapping:
#   Fill    = 10 / 0
#   Fit     =  6 / 0
#   Stretch =  2 / 0
#   Tile    =  0 / 1
#   Center  =  0 / 0
#   Span    = 22 / 0
$styles = @{
    Fill    = @(10, 0)
    Fit     = @(6, 0)
    Stretch = @(2, 0)
    Tile    = @(0, 1)
    Center  = @(0, 0)
    Span    = @(22, 0)
}
$wallpaperStyle, $tileWallpaper = $styles[$Style]

Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value $wallpaperStyle -Force
Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name TileWallpaper   -Value $tileWallpaper   -Force

# --- Apply wallpaper ------------------------------------------------------
$applied = $false
try {
    $code = @'
using System;
using System.Runtime.InteropServices;
public class WallpaperHelper {
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    public static extern bool SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);
}
'@
    if (-not ('WallpaperHelper' -as [type])) {
        Add-Type -TypeDefinition $code -ErrorAction Stop
    }
    # SPI_SETDESKWALLPAPER = 20, SPIF_UPDATEINIFILE | SPIF_SENDCHANGE = 3
    $applied = [WallpaperHelper]::SystemParametersInfo(20, 0, $Path, 3)
} catch {
    Write-Warning "API method failed: $($_.Exception.Message)"
}

# Fallback: rundll32 + refresh
if (-not $applied) {
    Write-Host "Falling back to rundll32..." -ForegroundColor Yellow
    Start-Process rundll32.exe -ArgumentList 'user32.dll,UpdatePerUserSystemParameters,1,True' -Wait
    $applied = $true
}

Write-Host "Wallpaper set to '$Style' style." -ForegroundColor Green
[pscustomobject]@{
    Wallpaper = (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper
    Style     = $Style
    File      = $Path
} | Format-List
