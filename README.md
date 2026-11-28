# Windows Utility Scripts

Two PowerShell scripts for Windows maintenance and personalization:

| Script | Purpose |
|---|---|
| `Set-WaifuWallpaper.ps1` | Downloads an anime wallpaper and sets it as the desktop background |
| `Setup-PC.ps1` | All-in-one: cleanup, OpenCode install, and logon automation |

---

## Set-WaifuWallpaper.ps1

Downloads an anime wallpaper and applies it as the current user's desktop background.

### Features

- Downloads the image with `Invoke-WebRequest`
- Saves it to `%LOCALAPPDATA%\Wallpapers`
- Applies it via `SystemParametersInfo` (`SPI_SETDESKWALLPAPER`), with a `rundll32` fallback
- Supports every Windows wallpaper fit style

### Usage

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Set-WaifuWallpaper.ps1

# Options
.\Set-WaifuWallpaper.ps1 -Url "https://example.com/wallpaper.jpg"
.\Set-WaifuWallpaper.ps1 -Style Center     # Fill, Fit, Stretch, Tile, Center, Span
.\Set-WaifuWallpaper.ps1 -Path "D:\Wallpapers\marin.jpg"
```

Default wallpaper: Kitagawa Marin (*Sono Bisque Doll wa Koi wo Suru*) — 4K, SFW.

---

## Setup-PC.ps1

Single combined script that replaces the former cleanup, OpenCode installer, startup orchestrator and task installer.

### Modes

| Mode | What it does |
|---|---|
| `Setup` (default) | Cleanup + install OpenCode + register the logon task |
| `Cleanup` | Remove Edge/Firefox/Chrome, install LibreWolf, prune Python, remove Epic Games and Visual Studio 2022 |
| `InstallOpenCode` | Install OpenCode (binary or npm) |
| `RegisterStartup` | Register the `OpenCode-PC-Setup` logon task |
| `UnregisterStartup` | Remove the logon task |
| `Logon` | What the scheduled task runs: wallpaper (if its script is present), OpenCode if missing, one-time cleanup |

### Cleanup details

1. **Microsoft Edge** — `setup.exe --uninstall --system-level --force-uninstall` (WebView2 preserved)
2. **Firefox** and **Chrome** — winget first, then their uninstallers
3. **LibreWolf** — winget → Chocolatey → official GitLab installer fallback
4. **Python** — removes every 3.x except `-KeepPythonVersion` (default **3.15**), including Store packages
5. **Epic Games** — launcher, `Epic*` services, scheduled tasks
6. **Visual Studio 2022** — all 17.x installs via `vs_installer.exe`
7. `-RemoveLeftovers` — deletes leftover Epic/VS Installer folders

### Safety

- Self-elevates via UAC for `Setup`, `Cleanup`, `RegisterStartup`, `UnregisterStartup`
- `YES` confirmation unless `-Force` (interactive modes only)
- `-DryRun` previews everything
- Logs to `%LOCALAPPDATA%\opencode-setup\`

### Usage

```powershell
# Preview the full setup
.\Setup-PC.ps1 -DryRun

# Full setup (prompts for confirmation)
.\Setup-PC.ps1

# Unattended full setup
.\Setup-PC.ps1 -Mode Setup -Force

# Cleanup only
.\Setup-PC.ps1 -Mode Cleanup -SkipEdge -KeepPythonVersion 3.13

# OpenCode only
.\Setup-PC.ps1 -Mode InstallOpenCode

# Register the logon task and run it now
.\Setup-PC.ps1 -Mode RegisterStartup -RunStartupNow

# Remove the logon task
.\Setup-PC.ps1 -Mode UnregisterStartup
```

### Parameters

| Parameter | Description |
|---|---|
| `-Mode` | `Setup`, `Cleanup`, `InstallOpenCode`, `RegisterStartup`, `UnregisterStartup`, `Logon` |
| `-DryRun` | Preview actions without changes |
| `-Force` | Skip confirmation / reinstall OpenCode |
| `-KeepPythonVersion` | Python `major.minor` to keep (default `3.15`) |
| `-SkipEdge` | Keep Microsoft Edge |
| `-SkipWallpaper` | Logon mode: don't run the wallpaper script |
| `-RemoveLeftovers` | Delete leftover install folders |
| `-CleanupEveryBoot` | Logon mode: cleanup on every logon instead of once |
| `-DelaySeconds` | Logon task delay (default 30) |
| `-RunStartupNow` | Start the task right after registering |
| `-TaskName` | Scheduled task name (default `OpenCode-PC-Setup`) |
| `-LogPath` | Custom log file |

### Startup behavior

`-Mode RegisterStartup` creates scheduled task **`OpenCode-PC-Setup`**:

- Trigger: at logon for the current user
- Runs with **highest privileges** (no UAC prompt)
- Delay: 30 s (configurable)
- Action: `powershell.exe -File Setup-PC.ps1 -Mode Logon ...`

`Logon` mode then:

1. Applies the wallpaper (only if `Set-WaifuWallpaper.ps1` is next to `Setup-PC.ps1`)
2. Installs OpenCode if missing
3. Runs cleanup **once per machine** (marker: `%LOCALAPPDATA%\opencode-setup\cleanup.done`)

The cleanup is once-only because running uninstalls every boot would repeatedly try to remove already-removed apps. To allow another cleanup:

```powershell
Remove-Item "$env:LOCALAPPDATA\opencode-setup\cleanup.done" -Force
```

Use `-CleanupEveryBoot` only if you really want cleanup on every logon.

Logs: `%LOCALAPPDATA%\opencode-setup\startup.log` (logon) and `setup-*.log` / `cleanup-*.log`.

### Warnings

- Removing Edge can break Windows Help, web search results, Widgets and some WebView2 apps.
- Uninstalling Visual Studio removes its workloads; reboot afterwards.
- `3.15` may not exist on your machine yet — if it is not installed, cleanup would leave no Python. Use `-KeepPythonVersion` with your real version.
- On ephemeral machines (e.g. GitHub Actions runners) all changes vanish with the VM.

---

## License

MIT
