# Waifu Wallpaper Script

A PowerShell script that downloads an anime wallpaper and sets it as the current user's Windows desktop background. No Administrator rights required.

## Features

- Downloads the image with `Invoke-WebRequest`
- Saves it to a persistent per-user folder (`%LOCALAPPDATA%\Wallpapers`)
- Applies it via the Win32 `SystemParametersInfo` API (`SPI_SETDESKWALLPAPER`)
- Falls back to `rundll32 user32.dll,UpdatePerUserSystemParameters` if the API call fails
- Supports all Windows wallpaper fit styles

## Usage

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Set-WaifuWallpaper.ps1
```

### Options

```powershell
# Use a different image
.\Set-WaifuWallpaper.ps1 -Url "https://example.com/wallpaper.jpg"

# Change the fit style: Fill, Fit, Stretch, Tile, Center, Span
.\Set-WaifuWallpaper.ps1 -Style Center

# Custom save location
.\Set-WaifuWallpaper.ps1 -Path "D:\Wallpapers\marin.jpg"
```

## Default wallpaper

Kitagawa Marin (*Sono Bisque Doll wa Koi wo Suru*) — 4K (3840x2160), SFW.

## Notes

- Changes apply to the current user only (`HKCU`).
- On ephemeral machines (e.g. GitHub Actions runners) the wallpaper disappears when the machine is destroyed.

## License

MIT
