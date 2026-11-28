<#
.SYNOPSIS
    All-in-one Windows setup script: cleanup, OpenCode install, and logon automation.

.DESCRIPTION
    Combines the former Cleanup-Workstation.ps1, Install-OpenCode.ps1, Startup.ps1 and
    Install-StartupTasks.ps1 into a single file.

    Modes:
      Setup              Cleanup + install OpenCode + register the logon task (default)
      Cleanup            Remove Edge/Firefox/Chrome, install LibreWolf, prune Python,
                         remove Epic Games and Visual Studio 2022
      InstallOpenCode    Install OpenCode (binary or npm)
      RegisterStartup    Register the "OpenCode-PC-Setup" logon task
      UnregisterStartup  Remove the logon task
      Logon              What the scheduled task runs: OpenCode if missing, one-time
                         cleanup, and the wallpaper script if it sits next to this file

    The wallpaper stays in its own script (Set-WaifuWallpaper.ps1) and is only invoked
    by Logon mode when that file exists.

.PARAMETER Mode
    Setup (default), Cleanup, InstallOpenCode, RegisterStartup, UnregisterStartup, Logon.

.PARAMETER DryRun
    Preview actions without changing anything.

.PARAMETER Force
    Skip interactive confirmation (Cleanup/Setup) and reinstall OpenCode over an existing binary.

.PARAMETER KeepPythonVersion
    Python major.minor to keep. Default: 3.15

.PARAMETER SkipEdge
    Do not remove Microsoft Edge.

.PARAMETER SkipWallpaper
    Logon mode: do not run Set-WaifuWallpaper.ps1.

.PARAMETER RemoveLeftovers
    Delete leftover install folders (Epic, VS Installer).

.PARAMETER CleanupEveryBoot
    Logon mode: run cleanup on every logon instead of once.

.PARAMETER DelaySeconds
    RegisterStartup: delay before the task runs at logon. Default: 30

.PARAMETER RunStartupNow
    RegisterStartup: start the task immediately after registering.

.PARAMETER TaskName
    Scheduled task name. Default: OpenCode-PC-Setup

.PARAMETER LogPath
    Custom log file. Defaults to %LOCALAPPDATA%\opencode-setup\<mode>-<timestamp>.log

.EXAMPLE
    .\Setup-PC.ps1 -DryRun

.EXAMPLE
    .\Setup-PC.ps1 -Mode Setup -Force

.EXAMPLE
    .\Setup-PC.ps1 -Mode Cleanup -SkipEdge -KeepPythonVersion 3.13

.EXAMPLE
    .\Setup-PC.ps1 -Mode InstallOpenCode -Force

.EXAMPLE
    .\Setup-PC.ps1 -Mode RegisterStartup -RunStartupNow

.EXAMPLE
    .\Setup-PC.ps1 -Mode UnregisterStartup

.NOTES
    Removing Edge can break Windows Help, web search results, Widgets and some
    WebView2-dependent apps. Edge WebView2 runtime is intentionally preserved.
#>
#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Setup', 'Cleanup', 'InstallOpenCode', 'RegisterStartup', 'UnregisterStartup', 'Logon')]
    [string]$Mode = 'Setup',

    [switch]$DryRun,
    [switch]$Force,

    [string]$KeepPythonVersion = '3.15',
    [switch]$SkipEdge,
    [switch]$SkipWallpaper,
    [switch]$RemoveLeftovers,
    [switch]$CleanupEveryBoot,

    [int]$DelaySeconds = 30,
    [switch]$RunStartupNow,
    [string]$TaskName = 'OpenCode-PC-Setup',

    [string]$LogPath
)

$ErrorActionPreference = 'Continue'

# ------------------------------------------------------------------- paths
$stateDir = Join-Path $env:LOCALAPPDATA 'opencode-setup'
if (-not (Test-Path $stateDir)) { New-Item -ItemType Directory -Path $stateDir -Force | Out-Null }
$marker = Join-Path $stateDir 'cleanup.done'

if (-not $LogPath) {
    $LogPath = if ($Mode -eq 'Logon') {
        Join-Path $stateDir 'startup.log'
    } else {
        Join-Path $stateDir ("{0}-{1:yyyyMMdd-HHmmss}.log" -f $Mode.ToLower(), (Get-Date))
    }
}
$logDir = Split-Path -Parent $LogPath
if ($logDir -and -not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
if ($Mode -ne 'Logon' -and (Test-Path $LogPath)) { Remove-Item $LogPath -Force -ErrorAction SilentlyContinue }

# ----------------------------------------------------------------- logging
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

# ------------------------------------------------------------- admin/elevate
function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

$needsAdmin = $Mode -in @('Setup', 'Cleanup', 'RegisterStartup', 'UnregisterStartup')
if ($needsAdmin -and -not (Test-Admin) -and -not $DryRun) {
    Write-Host 'Administrator rights required. Relaunching elevated...' -ForegroundColor Yellow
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

Write-Log "Mode=$Mode  DryRun=$DryRun  Log=$LogPath" 'STEP'

# ----------------------------------------------------------------- helpers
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
                DisplayName          = $_.DisplayName
                DisplayVersion       = $_.DisplayVersion
                Publisher            = $_.Publisher
                InstallLocation      = $_.InstallLocation
                UninstallString      = $_.UninstallString
                QuietUninstallString = $_.QuietUninstallString
                RegistryKey          = $_.PSPath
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
    param([Parameter(Mandatory)] $Entry, [string]$WingetId)

    $name = $Entry.DisplayName
    if ($DryRun) { Write-Log "[dry-run] Would uninstall: $name" 'WARN'; return $true }

    Write-Log "Uninstalling: $name" 'STEP'

    if ($WingetId -and (Invoke-Winget @('uninstall', '--id', $WingetId, '-e', '--silent'))) {
        Write-Log "Uninstalled via winget: $name" 'OK'
        return $true
    }

    $cmd = if ($Entry.QuietUninstallString) { $Entry.QuietUninstallString } else { $Entry.UninstallString }
    if (-not $cmd) { Write-Log "No uninstall command for $name" 'WARN'; return $false }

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

# --------------------------------------------------------------- cleanup
function Invoke-Cleanup {
    Write-Log '=== Cleanup ===' 'STEP'
    $programs = Get-InstalledProgram

    # --- Edge
    if ($SkipEdge) {
        Write-Log 'Skipping Edge (-SkipEdge).' 'WARN'
    } else {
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

        if (-not $edgeSetup) {
            Write-Log 'Microsoft Edge installer not found (may already be absent).' 'WARN'
        } elseif ($DryRun) {
            Write-Log '[dry-run] Would uninstall Microsoft Edge (stable).' 'WARN'
        } else {
            Write-Log "Uninstalling Microsoft Edge via $edgeSetup" 'STEP'
            Start-Process -FilePath $edgeSetup -ArgumentList '--uninstall --system-level --verbose-logging --force-uninstall' -Wait -NoNewWindow
            Write-Log 'Microsoft Edge removed.' 'OK'
        }
    }

    # --- Firefox / Chrome
    foreach ($e in $programs | Where-Object { $_.DisplayName -match '^(Mozilla Firefox|Firefox)' }) {
        Uninstall-Program -Entry $e -WingetId 'Mozilla.Firefox' | Out-Null
    }
    foreach ($e in $programs | Where-Object { $_.DisplayName -match '^Google Chrome' }) {
        Uninstall-Program -Entry $e -WingetId 'Google.Chrome' | Out-Null
    }

    # --- LibreWolf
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

    # --- Python
    Write-Log '--- Python ---' 'STEP'
    $pythons = Get-InstalledProgram | Where-Object { $_.DisplayName -match '^Python\s+3\.\d+' }
    if (-not $pythons) { Write-Log 'No Python installations found in registry.' 'WARN' }

    foreach ($p in $pythons) {
        if ($p.DisplayName -notmatch '(\d+\.\d+(\.\d+)?)') { continue }
        $version = $Matches[1]
        $short = ($version -split '\.')[0..1] -join '.'

        if ($short -eq $KeepPythonVersion -or $version -like "$KeepPythonVersion*") {
            Write-Log "Keeping Python $version ($($p.DisplayName))." 'OK'
            continue
        }
        Uninstall-Program -Entry $p -WingetId "Python.Python.$short" | Out-Null
    }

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

    # --- Epic
    Write-Log '--- Epic Games ---' 'STEP'
    $epic = Get-InstalledProgram | Where-Object {
        $_.DisplayName -match '^Epic Games' -or ($_.Publisher -match 'Epic Games' -and $_.DisplayName -match 'Epic')
    }
    if (-not $epic) { Write-Log 'No Epic Games entries found.' 'WARN' }
    foreach ($e in $epic) {
        $wingetId = if ($e.DisplayName -match 'Launcher') { 'EpicGames.EpicGamesLauncher' } else { $null }
        Uninstall-Program -Entry $e -WingetId $wingetId | Out-Null
    }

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

    foreach ($task in Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -match '(?i)^Epic' }) {
        if ($DryRun) {
            Write-Log "[dry-run] Would unregister scheduled task $($task.TaskName)" 'WARN'
        } else {
            Unregister-ScheduledTask -TaskName $task.TaskName -Confirm:$false -ErrorAction SilentlyContinue
            Write-Log "Unregistered task $($task.TaskName)" 'OK'
        }
    }

    # --- Visual Studio 2022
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

    # --- leftovers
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

    Write-Log 'Cleanup finished.' 'OK'
}

# ------------------------------------------------------------ OpenCode
function Get-CommandPath([string]$Name) {
    (Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1).Source
}

function Add-UserPath([string]$Directory) {
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if ($userPath) { $parts = $userPath -split ';' | Where-Object { $_ } }
    if ($parts -notcontains $Directory) {
        [Environment]::SetEnvironmentVariable('Path', ((@($parts) + $Directory) -join ';'), 'User')
        Write-Log "Added to user PATH: $Directory" 'OK'
    }
    if (($env:Path -split ';') -notcontains $Directory) { $env:Path = "$env:Path;$Directory" }
}

function Install-OpenCodeBinary {
    Write-Log 'Installing OpenCode standalone binary...' 'STEP'
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
    $url = "https://opencode.ai/update/api/latest/cli/opencode/opencode-windows-$arch.zip"
    $dest = Join-Path $env:LOCALAPPDATA 'Programs\opencode'
    $existing = Join-Path $dest 'opencode.exe'

    if ((Test-Path $existing) -and -not $Force) {
        Write-Log "OpenCode already present at $existing (use -Force to reinstall)." 'OK'
        Add-UserPath $dest
        return $existing
    }

    if ($DryRun) {
        Write-Log "[dry-run] Would download $url and extract to $dest" 'WARN'
        return $null
    }

    $zip = Join-Path $env:TEMP "opencode-windows-$arch.zip"
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    Write-Log ("Downloaded {0} MB" -f [math]::Round((Get-Item $zip).Length / 1MB, 1)) 'OK'

    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Expand-Archive -Path $zip -DestinationPath $dest -Force
    Remove-Item $zip -Force -ErrorAction SilentlyContinue

    $exe = Get-ChildItem $dest -Recurse -Filter 'opencode.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $exe) { throw "opencode.exe not found after extracting to $dest" }
    if ($exe.DirectoryName -ne $dest) {
        Copy-Item $exe.FullName (Join-Path $dest 'opencode.exe') -Force
        $exe = Get-Item (Join-Path $dest 'opencode.exe')
    }

    Write-Log "Installed: $($exe.FullName)" 'OK'
    Add-UserPath $dest
    return $exe.FullName
}

function Ensure-Node {
    if (Get-CommandPath 'npm') { return $true }
    Write-Log 'Node.js/npm not found. Installing Node.js LTS...' 'WARN'
    if ($DryRun) { Write-Log '[dry-run] Would install Node.js LTS via winget or choco.' 'WARN'; return $false }

    $installed = $false
    if (Get-CommandPath 'winget') {
        & winget install --id OpenJS.NodeJS.LTS -e --silent --accept-source-agreements --accept-package-agreements --disable-interactivity 2>&1 |
            ForEach-Object { Write-Log "  $_" }
        if ($LASTEXITCODE -eq 0) { $installed = $true }
    }
    if (-not $installed -and (Get-CommandPath 'choco')) {
        & choco install nodejs-lts -y --no-progress 2>&1 | ForEach-Object { Write-Log "  $_" }
        if ($LASTEXITCODE -eq 0) { $installed = $true }
    }

    $env:Path = (@(
        [Environment]::GetEnvironmentVariable('Path', 'Machine'),
        [Environment]::GetEnvironmentVariable('Path', 'User')
    ) | Where-Object { $_ }) -join ';'

    return [bool](Get-CommandPath 'npm')
}

function Install-OpenCodeNpm {
    Write-Log 'Installing @opencode/cli via npm...' 'STEP'
    if (-not (Ensure-Node)) {
        if ($DryRun) { return $null }
        throw 'npm is unavailable and Node.js could not be installed.'
    }
    if ($DryRun) { Write-Log '[dry-run] Would run: npm install -g @opencode/cli' 'WARN'; return $null }

    & npm install -g '@opencode/cli' 2>&1 | ForEach-Object { Write-Log "  $_" }
    if ($LASTEXITCODE -ne 0) { throw "npm install failed with exit code $LASTEXITCODE" }
    $cmd = Get-CommandPath 'opencode'
    Write-Log "Installed via npm: $cmd" 'OK'
    return $cmd
}

function Install-OpenCode {
    if ((Get-CommandPath 'opencode') -or (Test-Path (Join-Path $env:LOCALAPPDATA 'Programs\opencode\opencode.exe'))) {
        if (-not $Force) {
            Write-Log 'OpenCode is already installed (use -Force to reinstall).' 'OK'
            return
        }
    }
    if (Get-CommandPath 'npm') {
        Write-Log 'npm detected -> using npm method.' 'INFO'
        $result = Install-OpenCodeNpm
    } else {
        Write-Log 'npm not found -> using standalone binary.' 'INFO'
        $result = Install-OpenCodeBinary
    }

    if (-not $DryRun) {
        $verify = Get-CommandPath 'opencode'
        if (-not $verify) {
            $candidate = Join-Path $env:LOCALAPPDATA 'Programs\opencode\opencode.exe'
            if (Test-Path $candidate) { $verify = $candidate }
        }
        if ($verify) {
            try {
                $ver = & $verify --version 2>&1 | Select-Object -First 1
                Write-Log "Verified: $verify ($ver)" 'OK'
            } catch {
                Write-Log "Could not run --version: $($_.Exception.Message)" 'WARN'
            }
        }
    }
}

# ------------------------------------------------------- startup task
function Register-StartupTask {
    Write-Log '=== Register startup task ===' 'STEP'
    if ($DryRun) {
        Write-Log "[dry-run] Would register scheduled task '$TaskName' at logon." 'WARN'
        return
    }

    $psArgs = @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-WindowStyle', 'Hidden',
        '-File', "`"$PSCommandPath`"",
        '-Mode', 'Logon',
        '-KeepPythonVersion', $KeepPythonVersion
    )
    if ($SkipEdge)        { $psArgs += '-SkipEdge' }
    if ($SkipWallpaper)   { $psArgs += '-SkipWallpaper' }
    if ($CleanupEveryBoot) { $psArgs += '-CleanupEveryBoot' }

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ($psArgs -join ' ')

    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $trigger.Delay = "PT${DelaySeconds}S"

    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest

    $settings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -StartWhenAvailable `
        -MultipleInstances IgnoreNew `
        -ExecutionTimeLimit ([TimeSpan]::Zero)

    Register-ScheduledTask `
        -TaskName $TaskName `
        -Action $action `
        -Trigger $trigger `
        -Principal $principal `
        -Settings $settings `
        -Description 'Applies wallpaper, installs OpenCode, and runs the one-time PC cleanup at logon.' `
        -Force | Out-Null

    Write-Log "Registered '$TaskName' for $user (delay ${DelaySeconds}s, highest privileges)." 'OK'

    if ($RunStartupNow) {
        Start-ScheduledTask -TaskName $TaskName
        Write-Log "Started '$TaskName' now." 'OK'
    }
}

function Unregister-StartupTask {
    Write-Log '=== Remove startup task ===' 'STEP'
    if ($DryRun) {
        Write-Log "[dry-run] Would remove scheduled task '$TaskName'." 'WARN'
        return
    }
    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $existing) {
        Write-Log "Task '$TaskName' is not registered." 'WARN'
        return
    }
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Log "Removed scheduled task '$TaskName'." 'OK'
}

# ------------------------------------------------------------- logon run
function Invoke-LogonRun {
    Write-Log '=== Logon run begin ===' 'STEP'

    if (-not $SkipWallpaper) {
        $wallpaper = Join-Path (Split-Path -Parent $PSCommandPath) 'Set-WaifuWallpaper.ps1'
        if (Test-Path $wallpaper) {
            try {
                & $wallpaper *>&1 | Where-Object { $_ -is [string] } | ForEach-Object { Write-Log "  $_" }
                Write-Log 'Wallpaper: applied.' 'OK'
            } catch {
                Write-Log "Wallpaper failed: $($_.Exception.Message)" 'ERROR'
            }
        } else {
            Write-Log "Wallpaper script not found: $wallpaper" 'WARN'
        }
    } else {
        Write-Log 'Wallpaper: skipped (-SkipWallpaper).' 'WARN'
    }

    if ((Get-CommandPath 'opencode') -or (Test-Path (Join-Path $env:LOCALAPPDATA 'Programs\opencode\opencode.exe'))) {
        Write-Log 'OpenCode: already installed.' 'OK'
    } else {
        Install-OpenCode
    }

    if (-not $CleanupEveryBoot -and (Test-Path $marker)) {
        Write-Log 'Cleanup: already completed previously (marker exists).' 'OK'
    } elseif (-not (Test-Admin)) {
        Write-Log 'Cleanup: requires Administrator; skipped.' 'WARN'
    } else {
        Invoke-Cleanup
        if (-not $DryRun) {
            Set-Content -Path $marker -Value ("Completed {0:o}" -f (Get-Date)) -Encoding UTF8
            Write-Log 'Cleanup: marker written.' 'OK'
        }
    }

    Write-Log '=== Logon run end ===' 'STEP'
}

# ---------------------------------------------------------------- dispatch
switch ($Mode) {
    'Cleanup' {
        if (-not $Force -and -not $DryRun) {
            $answer = Read-Host 'This will uninstall Edge, Firefox, Chrome, old Python, Epic Games and Visual Studio 2022. Type YES to continue'
            if ($answer -ne 'YES') { Write-Log 'Aborted by user.' 'WARN'; return }
        }
        Invoke-Cleanup
    }
    'InstallOpenCode' { Install-OpenCode }
    'RegisterStartup' { Register-StartupTask }
    'UnregisterStartup' { Unregister-StartupTask }
    'Logon' { Invoke-LogonRun }
    'Setup' {
        if (-not $Force -and -not $DryRun) {
            $answer = Read-Host 'Setup will run the cleanup, install OpenCode and register the logon task. Type YES to continue'
            if ($answer -ne 'YES') { Write-Log 'Aborted by user.' 'WARN'; return }
        }
        Invoke-Cleanup
        if (-not $DryRun) {
            Set-Content -Path $marker -Value ("Completed {0:o}" -f (Get-Date)) -Encoding UTF8
        }
        Install-OpenCode
        Register-StartupTask
    }
}

Write-Log 'Done.' 'STEP'
Write-Log "Log: $LogPath" 'INFO'
