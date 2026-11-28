# Windows Utility Scripts

A small collection of PowerShell scripts for Windows maintenance and personalization. No Administrator rights are required for the wallpaper script; the cleanup script requires elevation.

## Scripts

| Script | Purpose |
|---|---|
| `Set-WaifuWallpaper.ps1` | Downloads an anime wallpaper and sets it as the desktop background |
| `Cleanup-Workstation.ps1` | Removes Edge/Firefox/Chrome, installs LibreWolf, prunes Python, removes Epic Games and Visual Studio 2022 |

---

## Set-WaifuWallpaper.ps1

Downloads an anime wallpaper and applies it as the current user's desktop background.

### Features

- Downloads the image with `Invoke-WebRequest`
- Saves it to a persistent per-user folder (`%LOCALAPPDATA%\Wallpapers`)
- Applies it via the Win32 `SystemParametersInfo` API (`SPI_SETDESKWALLPAPER`)
- Falls back to `rundll32 user32.dll,UpdatePerUserSystemParameters`
- Supports every Windows wallpaper fit style

### Usage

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

Default wallpaper: Kitagawa Marin (*Sono Bisque Doll wa Koi wo Suru*) — 4K, SFW.

---

## Cleanup-Workstation.ps1

Destructive maintenance script for a personal Windows PC. **Run as Administrator.**

### What it does

1. **Uninstalls Microsoft Edge** (stable), **Mozilla Firefox**, **Google Chrome**
   - Edge is removed with its own `setup.exe --uninstall --system-level --force-uninstall`
   - Edge WebView2 runtime is intentionally preserved
2. **Installs LibreWolf** — tries winget, then Chocolatey, then the official GitLab release installer
3. **Uninstalls every Python 3.x except the kept version** (default **3.15**)
   - Covers python.org installs, MSI entries, and Microsoft Store Python packages
4. **Uninstalls Epic Games Launcher** plus any Epic services and scheduled tasks
5. **Uninstalls Visual Studio 2022** (all 17.x installs) using `vs_installer.exe`

### Safety features

- Self-elevates via UAC when not running as Administrator
- Creates a **System Restore point** first (unless `-SkipRestorePoint`)
- Logs every action to the Desktop (`cleanup-<timestamp>.log`)
- Interactive `YES` confirmation unless `-Force` is passed
- `-DryRun` previews every action without changing anything

### Usage

```powershell
# Preview only
.\Cleanup-Workstation.ps1 -DryRun

# Run for real (prompts for confirmation)
.\Cleanup-Workstation.ps1

# Fully unattended
.\Cleanup-Workstation.ps1 -Force

# Keep a different Python version
.\Cleanup-Workstation.ps1 -Force -KeepPythonVersion 3.13

# Keep Edge (recommended on managed/locked-down systems)
.\Cleanup-Workstation.ps1 -SkipEdge

# Also delete leftover folders (Epic, VS Installer)
.\Cleanup-Workstation.ps1 -Force -RemoveLeftovers
```

### Parameters

| Parameter | Description |
|---|---|
| `-DryRun` | Preview actions without making changes |
| `-Force` | Skip the interactive confirmation |
| `-KeepPythonVersion` | Python `major.minor` to keep (default `3.15`) |
| `-SkipEdge` | Do not remove Microsoft Edge |
| `-SkipRestorePoint` | Do not create a restore point |
| `-RemoveLeftovers` | Delete leftover install folders |
| `-LogPath` | Custom log file path |

### Warnings

- Removing Edge can break Windows Help, web search results, Widgets and some WebView2 apps.
- Uninstalling Visual Studio removes its workloads; a reboot is recommended afterwards.
- Only run on a PC you own and can reinstall software on.
- On ephemeral machines (e.g. GitHub Actions runners) all changes disappear with the VM.

---

## License

MIT
