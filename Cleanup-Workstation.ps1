<#
.SYNOPSIS
    Workstation cleanup: removes selected browsers/apps, installs LibreWolf,
    prunes old Python versions, removes Epic Games, and uninstalls Visual Studio 2022.

.DESCRIPTION
    Destructive maintenance script. Run as Administrator. Creates a System Restore
    point first (unless -SkipRestorePoint), logs every action, and supports -DryRun.

    What it does:
      1. Uninstalls Microsoft Edge (stable), Mozilla Firefox, Google Chrome
      2. Installs LibreWolf (winget -> chocolatey -> GitLab installer fallback)
      3. Uninstalls every Python 3.x except the version you keep (default 3.15)
      4. Uninstalls Epic Games Launcher + Epic services/tasks
      5. Uninstalls Visual Studio 2022 (all 17.x installs via vs_installer)

.PARAMETER DryRun
    Show what would happen without changing anything.

.PARAMETER Force
    Skip the interactive confirmation prompt.

.PARAMETER KeepPythonVersion
    Python major.minor to keep. Default: 3.15

.PARAMETER SkipEdge
    Do not remove Microsoft Edge (recommended on managed/locked-down systems).

.PARAMETER SkipRestorePoint
    Do not create a System Restore point.

.PARAMETER RemoveLeftovers
    Also delete leftover folders (Epic, VS Installer, LibreWolf temp files).

.EXAMPLE
    .\Cleanup-Workstation.ps1 -DryRun

.EXAMPLE
    .\Cleanup-Workstation.ps1 -Force -KeepPythonVersion 3.15

.NOTES
    Removing Edge can break Windows Help, Search web results, Widgets and some
    WebView2-dependent apps. Edge WebView2 runtime is intentionally NOT removed.
#>
#Requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Force,
    [string]$KeepPythonVersion = '3.15',
    [switch]$SkipEdge,
    [switch]$SkipRestorePoint,
    [switch]$RemoveLeftovers,
    [string]$LogPath = (Join-Path ([Environment]::GetFolderPath('Desktop')) ("cleanup-{0:yyyyMMdd-HHmmss}.log" -f (Get-Date)))
)

$ErrorActionPreference = 'Continue'

# ---------------------------------------------------------------- elevation
function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Admin)) {
    if ($DryRun) {
        Write-Host 'WARNING: not elevated. -DryRun continues read-only.' -ForegroundColor Yellow
    } else {
        Write-Host 'Elevation required. Relaunching as Administrator...' -ForegroundColor Yellow
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
        foreach ($kv in $PSBoundParameters.GetEnumerator()) {
            if ($kv.Value -is [switch]) {
                if ($kv.Value.IsPresent) { $argList += "-$($kv.Key)" }
            } else {
                $argList += "-$($kv.Key)"; $argList += "`"$($kv.Value)`""
            }
        }
        Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
        return
    }
}

# ------------------------------------------------------------------ logging
$logDir = Split-Path -Parent $LogPath
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
if (Test-Path $LogPath) { Remove-Item $LogPath -Force -ErrorAction SilentlyContinue }

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '[{0:yyyy-MM-dd HH:mm:ss}] [{1}] {2}' -f (Get-Date), $Level, $Message
    switch ($Level) {
        'ERROR' { Write-Host $line -ForegroundColor Red }
        'WARN'  { Write-Host $line -ForegroundColor Yellow }
        'OK'    { Write-Host $line -ForegroundColor Green }
        'STEP'  { Write-Host $line -ForegroundColor Cyan }
        default { Write-Host $line }
    }
    Add-Content -Path $LogPath -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
}

Write-Log "Cleanup started. Log: $LogPath" 'STEP'
Write-Log ("Mode: {0}" -f $(if ($DryRun) { 'DRY RUN' } else { 'LIVE' })) 'STEP'

if (-not $DryRun -and -not $Force) {
    Write-Host ''
    Write-Host 'This will UNINSTALL Edge, Firefox, Chrome, old Python versions, Epic Games and Visual Studio 2022.' -ForegroundColor Yellow
    $answer = Read-Host 'Type YES to continue'
    if ($answer -ne 'YES') { Write-Log 'Aborted by user.' 'WARN'; return }
}

# ------------------------------------------------------------ restore point
if (-not $DryRun -and -not $SkipRestorePoint) {
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
        Checkpoint-Computer -Description 'Before workstation cleanup' -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        Write-Log 'System Restore point created.' 'OK'
    } catch {
        Write-Log "Could not create restore point: $($_.Exception.Message)" 'WARN'
    }
}

# ------------------------------------------------------------------ helpers
function Invoke-Winget {
    param([string[]]$Arguments)
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { return $false }
    Write-Log ("  winget " + ($Arguments -join ' '))
    & winget @Arguments --accept-source-agreements --accept-package-agreements --disable-interactivity 2>&1 |
        ForEach-Object { Write-Log "    $_" }
    return ($LASTEXITCODE -eq 0)
}

function Get-InstalledProgram {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($key in $keys) {
        Get-ItemProperty -Path $key -ErrorAction SilentlyContinue | Where-Object {
            $_.DisplayName -and -not $_.SystemComponent
        } | ForEach-Object {
            [pscustomobject]@{
                DisplayName        = $_.DisplayName
                DisplayVersion     = $_.DisplayVersion
                Publisher          = $_.Publisher
                InstallLocation    = $_.InstallLocation
                UninstallString    = $_.UninstallString
                QuietUninstallString = $_.QuietUninstallString
                RegistryKey        = $_.PSPath
            }
        }
    }
}

function Split-UninstallCommand {
    param([string]$Command)
    $Command = $Command.Trim()
    if ($Command.StartsWith('"')) {
        $end = $Command.IndexOf('"', 1)
        if ($end -gt 0) {
            return [pscustomobject]@{
                Exe  = $Command.Substring(1, $end - 1)
                Args = $Command.Substring($end + 1).Trim()
            }
        }
    }
    $parts = $Command -split '\s+', 2
    return [pscustomobject]@{
        Exe  = $parts[0]
        Args = if ($parts.Count -gt 1) { $parts[1] } else { '' }
    }
}

function Uninstall-Program {
    param(
        [Parameter(Mandatory)] $Entry,
        [string]$WingetId
    )

    $name = $Entry.DisplayName
    if ($DryRun) { Write-Log "[dry-run] Would uninstall: $name" 'WARN'; return $true }

    Write-Log "Uninstalling: $name" 'STEP'

    if ($WingetId) {
        if (Invoke-Winget @('uninstall', '--id', $WingetId, '-e', '--silent')) {
            Write-Log "Uninstalled via winget: $name" 'OK'
            return $true
        }
    }

    $cmd = if ($Entry.QuietUninstallString) { $Entry.QuietUninstallString } else { $Entry.UninstallString }
    if (-not $cmd) { Write-Log "No uninstall command for $name" 'WARN'; return $false }

    # MSI-based
    if ($cmd -match '(?i)msiexec' -and $cmd -match '\{[0-9A-Fa-f\-]{36}\}') {
        $guid = $Matches[0]
        Write-Log "  msiexec /x $guid /qn /norestart"
        Start-Process msiexec.exe -ArgumentList "/x $guid /qn /norestart" -Wait -NoNewWindow
        Write-Log "Uninstalled (MSI): $name" 'OK'
        return $true
    }

    $split = Split-UninstallCommand $cmd
    if (-not (Test-Path $split.Exe)) { Write-Log "Uninstaller not found: $($split.Exe)" 'WARN'; return $false }

    $args = $split.Args
    if ($args -notmatch '(?i)(/s\b|/silent|/quiet|/qn|/verysilent|--uninstall|--silent|uninstall)') {
        $leaf = [IO.Path]::GetFileNameWithoutExtension($split.Exe).ToLower()
        switch -Regex ($leaf) {
            '^unins'  { $args = ($args + ' /VERYSILENT /SUPPRESSMSGBOXES /NORESTART').Trim() }
            '^helper' { $args = ($args + ' /S').Trim() }
            '^setup'  { $args = ($args + ' /S').Trim() }
            default   { $args = ($args + ' /S').Trim() }
        }
    }

    try {
        Write-Log "  $($split.Exe) $args"
        Start-Process -FilePath $split.Exe -ArgumentList $args -Wait -NoNewWindow -ErrorAction Stop
        Write-Log "Uninstalled: $name" 'OK'
        return $true
    } catch {
        Write-Log "Failed to uninstall $name : $($_.Exception.Message)" 'ERROR'
        return $false
    }
}

# ============================================================ 1. BROWSERS
Write-Log '--- Browsers ---' 'STEP'

$programs = Get-InstalledProgram

# Microsoft Edge (stable only; WebView2 untouched)
if (-not $SkipEdge) {
    $edgeRoots = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application')
    ) | Where-Object { Test-Path $_ }

    $edgeSetup = $null
    foreach ($edgeRoot in $edgeRoots) {
        $candidate = Get-ChildItem $edgeRoot -Directory -ErrorAction SilentlyContinue |
            Sort-Object { [version]($_.Name -replace '[^\d\.]', '') } -Descending -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName 'Installer\setup.exe' } |
            Where-Object { Test-Path $_ } |
            Select-Object -First 1
        if ($candidate) { $edgeSetup = $candidate; break }
    }
    if ($edgeSetup) {
        if ($DryRun) {
            Write-Log '[dry-run] Would uninstall Microsoft Edge (stable).' 'WARN'
        } else {
            Write-Log "Uninstalling Microsoft Edge via $edgeSetup" 'STEP'
            Start-Process -FilePath $edgeSetup -ArgumentList '--uninstall --system-level --verbose-logging --force-uninstall' -Wait -NoNewWindow
            Write-Log 'Microsoft Edge removed.' 'OK'
        }
    } else {
        Write-Log 'Microsoft Edge installer not found (may already be absent).' 'WARN'
    }
} else {
    Write-Log 'Skipping Edge (-SkipEdge).' 'WARN'
}

# Firefox
foreach ($e in $programs | Where-Object { $_.DisplayName -match '^(Mozilla Firefox|Firefox)' }) {
    Uninstall-Program -Entry $e -WingetId 'Mozilla.Firefox' | Out-Null
}

# Chrome
foreach ($e in $programs | Where-Object { $_.DisplayName -match '^Google Chrome' }) {
    Uninstall-Program -Entry $e -WingetId 'Google.Chrome' | Out-Null
}

# ======================================================== 2. LIBREWOLF
Write-Log '--- LibreWolf ---' 'STEP'
$librewolfInstalled = (Get-InstalledProgram | Where-Object { $_.DisplayName -match 'LibreWolf' }).Count -gt 0

if ($librewolfInstalled) {
    Write-Log 'LibreWolf already installed.' 'OK'
} elseif ($DryRun) {
    Write-Log '[dry-run] Would install LibreWolf.' 'WARN'
} else {
    $done = $false
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        if (Invoke-Winget @('install', '--id', 'LibreWolf.LibreWolf', '-e', '--silent')) { $done = $true }
    }
    if (-not $done -and (Get-Command choco -ErrorAction SilentlyContinue)) {
        Write-Log 'Trying Chocolatey...' 'WARN'
        & choco install librewolf -y --no-progress 2>&1 | ForEach-Object { Write-Log "  $_" }
        if ($LASTEXITCODE -eq 0) { $done = $true }
    }
    if (-not $done) {
        Write-Log 'Falling back to GitLab release installer...' 'WARN'
        try {
            $rel = Invoke-RestMethod -Uri 'https://gitlab.com/api/v4/projects/librewolf-community%2Fbrowser%2Fwindows/releases?per_page=1' -UseBasicParsing
            $asset = $rel[0].assets.links | Where-Object { $_.name -match '(?i)setup.*\.exe$' } | Select-Object -First 1
            if (-not $asset) { throw 'No setup .exe asset found in latest release.' }
            $installer = Join-Path $env:TEMP $asset.name
            Invoke-WebRequest -Uri $asset.url -OutFile $installer -UseBasicParsing
            Start-Process -FilePath $installer -ArgumentList '/S' -Wait
            Remove-Item $installer -Force -ErrorAction SilentlyContinue
            $done = $true
        } catch {
            Write-Log "LibreWolf install failed: $($_.Exception.Message)" 'ERROR'
        }
    }
    if ($done) { Write-Log 'LibreWolf installed.' 'OK' }
}

# ============================================================== 3. PYTHON
Write-Log '--- Python ---' 'STEP'
$programs = Get-InstalledProgram

$pythons = $programs | Where-Object { $_.DisplayName -match '^Python\s+3\.\d+' }
if (-not $pythons) { Write-Log 'No Python installations found in registry.' 'WARN' }

foreach ($p in $pythons) {
    $version = if ($p.DisplayName -match '(\d+\.\d+(\.\d+)?)') { $Matches[1] } else { $null }
    if (-not $version) { continue }
    $short = ($version -split '\.')[0..1] -join '.'

    if ($short -eq $KeepPythonVersion -or $version -like "$KeepPythonVersion*") {
        Write-Log "Keeping Python $version ($($p.DisplayName))." 'OK'
        continue
    }

    $wingetId = "Python.Python.$short"
    Uninstall-Program -Entry $p -WingetId $wingetId | Out-Null
}

# Microsoft Store Python
$storePythons = Get-AppxPackage -Name 'PythonSoftwareFoundation.Python.3.*' -ErrorAction SilentlyContinue
foreach ($sp in $storePythons) {
    if ($sp.Name -match 'Python\.(\d+\.\d+)' -and $Matches[1] -eq $KeepPythonVersion) {
        Write-Log "Keeping Store Python $($sp.Name)." 'OK'
        continue
    }
    if ($DryRun) {
        Write-Log "[dry-run] Would remove Appx $($sp.PackageFullName)" 'WARN'
    } else {
        try {
            Remove-AppxPackage -Package $sp.PackageFullName -ErrorAction Stop
            Write-Log "Removed Store Python $($sp.PackageFullName)" 'OK'
        } catch {
            Write-Log "Failed to remove $($sp.PackageFullName): $($_.Exception.Message)" 'ERROR'
        }
    }
}

# ================================================================ 4. EPIC
Write-Log '--- Epic Games ---' 'STEP'
$programs = Get-InstalledProgram

$epic = $programs | Where-Object {
    $_.DisplayName -match '^Epic Games' -or ($_.Publisher -match 'Epic Games' -and $_.DisplayName -match 'Epic')
}

if (-not $epic) { Write-Log 'No Epic Games entries found.' 'WARN' }

foreach ($e in $epic) {
    $wingetId = if ($e.DisplayName -match 'Launcher') { 'EpicGames.EpicGamesLauncher' } else { $null }
    Uninstall-Program -Entry $e -WingetId $wingetId | Out-Null
}

# Epic services
foreach ($svc in Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '(?i)^Epic' }) {
    if ($DryRun) {
        Write-Log "[dry-run] Would stop and delete service $($svc.Name)" 'WARN'
    } else {
        try {
            Stop-Service -Name $svc.Name -Force -ErrorAction SilentlyContinue
            & sc.exe delete $svc.Name | Out-Null
            Write-Log "Deleted service $($svc.Name)" 'OK'
        } catch {
            Write-Log "Could not delete service $($svc.Name): $($_.Exception.Message)" 'WARN'
        }
    }
}

# Epic scheduled tasks
foreach ($task in Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -match '(?i)^Epic' }) {
    if ($DryRun) {
        Write-Log "[dry-run] Would unregister scheduled task $($task.TaskName)" 'WARN'
    } else {
        Unregister-ScheduledTask -TaskName $task.TaskName -Confirm:$false -ErrorAction SilentlyContinue
        Write-Log "Unregistered task $($task.TaskName)" 'OK'
    }
}

# ======================================================= 5. VISUAL STUDIO
Write-Log '--- Visual Studio 2022 ---' 'STEP'
$vsInstaller = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vs_installer.exe'
$vswhere     = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'

$vsInstalls = @()
if (Test-Path $vswhere) {
    try {
        $json = & $vswhere -all -products * -format json 2>$null
        $vsInstalls = @($json | ConvertFrom-Json | Where-Object { $_.installationVersion -like '17.*' })
    } catch {
        Write-Log "vswhere failed: $($_.Exception.Message)" 'WARN'
    }
}

if (-not $vsInstalls) {
    # Fallback: registry entries for VS 2022
    $vsInstalls = @(Get-InstalledProgram | Where-Object {
        $_.DisplayName -match '^Visual Studio (Community|Professional|Enterprise|Build Tools) 2022'
    } | ForEach-Object {
        [pscustomobject]@{ installationPath = $_.InstallLocation; displayName = $_.DisplayName }
    })
}

if (-not $vsInstalls) {
    Write-Log 'No Visual Studio 2022 installation detected.' 'WARN'
} elseif (-not (Test-Path $vsInstaller)) {
    Write-Log "vs_installer.exe not found at $vsInstaller" 'ERROR'
} else {
    foreach ($vs in $vsInstalls) {
        $name = if ($vs.displayName) { $vs.displayName } else { $vs.installationPath }
        if ($DryRun) {
            Write-Log "[dry-run] Would uninstall $name" 'WARN'
            continue
        }
        Write-Log "Uninstalling $name" 'STEP'
        try {
            Start-Process -FilePath $vsInstaller `
                -ArgumentList "uninstall --installPath `"$($vs.installationPath)`" --quiet --norestart --nocache" `
                -Wait -NoNewWindow -ErrorAction Stop
            Write-Log "Uninstalled $name" 'OK'
        } catch {
            Write-Log "Failed to uninstall $name : $($_.Exception.Message)" 'ERROR'
        }
    }
}

# =========================================================== 6. LEFTOVERS
if ($RemoveLeftovers) {
    Write-Log '--- Leftovers ---' 'STEP'
    $leftovers = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Epic Games'),
        (Join-Path $env:ProgramData 'Epic'),
        (Join-Path $env:LOCALAPPDATA 'EpicGamesLauncher'),
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer')
    )
    foreach ($dir in $leftovers) {
        if (-not (Test-Path $dir)) { continue }
        if ($DryRun) {
            Write-Log "[dry-run] Would remove $dir" 'WARN'
        } else {
            try {
                Remove-Item $dir -Recurse -Force -ErrorAction Stop
                Write-Log "Removed $dir" 'OK'
            } catch {
                Write-Log "Could not remove $dir : $($_.Exception.Message)" 'WARN'
            }
        }
    }
}

# ============================================================== SUMMARY
Write-Log '--- Done ---' 'STEP'
$summary = [pscustomobject]@{
    LogFile        = $LogPath
    EdgeRemoved    = (-not $SkipEdge)
    LibreWolfReady = ((Get-InstalledProgram | Where-Object { $_.DisplayName -match 'LibreWolf' }).Count -gt 0)
    KeptPython     = $KeepPythonVersion
    RemainingPython = @(Get-InstalledProgram | Where-Object { $_.DisplayName -match '^Python\s+3\.\d+' } | Select-Object -ExpandProperty DisplayName) -join '; '
    RemainingEpic  = @(Get-InstalledProgram | Where-Object { $_.DisplayName -match '^Epic Games' } | Select-Object -ExpandProperty DisplayName) -join '; '
    RemainingVS    = @(Get-InstalledProgram | Where-Object { $_.DisplayName -match '^Visual Studio (Community|Professional|Enterprise|Build Tools) 2022' } | Select-Object -ExpandProperty DisplayName) -join '; '
}
$summary | Format-List

if (-not $DryRun) {
    Write-Log 'A reboot is recommended to finish removing Edge/VS components.' 'WARN'
}
