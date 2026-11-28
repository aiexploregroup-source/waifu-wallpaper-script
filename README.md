# Windows Utility Scripts

A small collection of PowerShell scripts for Windows maintenance and personalization. No Administrator rights are required for the wallpaper script; the cleanup script requires elevation.

## Scripts

| Script | Purpose |
|---|---|
| `Set-WaifuWallpaper.ps1` | Downloads an anime wallpaper and sets it as the desktop background |
| `Cleanup-Workstation.ps1` | Removes Edge/Firefox/Chrome, installs LibreWolf, prunes Python, removes Epic Games and Visual Studio 2022 |
| `Install-OpenCode.ps1` | Installs OpenCode (CLI binary, npm package, or Desktop app) |
| `Startup.ps1` | Logon orchestrator: wallpaper, OpenCode check, one-time cleanup |
| `Install-StartupTasks.ps1` | Registers/removes the logon scheduled task that runs `Startup.ps1` |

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

## Install-OpenCode.ps1

Installs [OpenCode](https://opencode.ai) on Windows. Windows package managers (winget/choco) are not supported by OpenCode, so this script uses the official methods:

| Method | What it does |
|---|---|
| `Binary` | Downloads the standalone `opencode.exe` ZIP to `%LOCALAPPDATA%\Programs\opencode` (no admin) |
| `Npm` | Installs Node.js LTS if needed, then `npm install -g @opencode/cli` |
| `Desktop` | Downloads and launches the OpenCode Desktop installer |
| `Auto` (default) | npm if Node.js is present, otherwise the standalone binary |

### Usage

```powershell
# Default (Auto)
.\Install-OpenCode.ps1

# Force the standalone binary
.\Install-OpenCode.ps1 -Method Binary

# ARM64 machine
.\Install-OpenCode.ps1 -Method Binary -Arch arm64

# Older CPU without AVX2
.\Install-OpenCode.ps1 -Method Binary -Arch x64-baseline

# npm install
.\Install-OpenCode.ps1 -Method Npm

# Desktop app
.\Install-OpenCode.ps1 -Method Desktop

# Preview only
.\Install-OpenCode.ps1 -DryRun
```

### Parameters

| Parameter | Description |
|---|---|
| `-Method` | `Auto`, `Binary`, `Npm`, or `Desktop` |
| `-Arch` | `x64`, `arm64`, or `x64-baseline` |
| `-DryRun` | Show what would happen without changing anything |
| `-Force` | Reinstall over an existing binary install |
| `-NoPath` | Do not add the install folder to the user PATH |
| `-LogPath` | Custom log file path |

### After install

```powershell
opencode
```

Then run `/connect` inside the TUI to add a provider.

---

## Automatic startup

`Install-StartupTasks.ps1` registers a Scheduled Task named **`OpenCode-PC-Setup`** that runs `Startup.ps1` at every logon with **highest privileges** (no UAC prompt). Registration needs Administrator rights and self-elevates.

`Startup.ps1` then:

1. Applies the wallpaper (every logon)
2. Installs OpenCode only if it is missing (every logon)
3. Runs `Cleanup-Workstation.ps1` **once per machine**, tracked by `%LOCALAPPDATA%\opencode-setup\cleanup.done`

### Register the task

```powershell
.\Install-StartupTasks.ps1
```

### Options

```powershell
# Register and run immediately
.\Install-StartupTasks.ps1 -RunNow

# Keep Edge during cleanup
.\Install-StartupTasks.ps1 -SkipEdge

# Keep a different Python version
.\Install-StartupTasks.ps1 -KeepPythonVersion 3.13

# Run cleanup on EVERY logon (not recommended)
.\Install-StartupTasks.ps1 -CleanupEveryBoot

# Remove the task
.\Install-StartupTasks.ps1 -Uninstall
```

### Why cleanup runs only once

The cleanup uninstalls software. Running it every boot would repeatedly try to remove already-removed apps and reinstall LibreWolf. To force another cleanup run, delete the marker:

```powershell
Remove-Item "$env:LOCALAPPDATA\opencode-setup\cleanup.done" -Force
```

Logs: `%LOCALAPPDATA%\opencode-setup\startup.log`

---

## License

MIT
