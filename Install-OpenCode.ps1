<#
.SYNOPSIS
    Installs OpenCode on Windows (CLI binary, npm package, or Desktop app).

.DESCRIPTION
    OpenCode does not support Windows package managers (winget/choco) directly, so this
    script uses the supported methods:

      Binary  - Downloads the standalone opencode.exe ZIP for your CPU architecture and
                installs it to %LOCALAPPDATA%\Programs\opencode (no admin required).
      Npm     - Installs Node.js LTS if missing, then `npm install -g @opencode/cli`.
      Desktop - Downloads the OpenCode Desktop installer (.exe) and runs it.

    The default (-Method Auto) uses npm when Node.js is already present, otherwise the
    standalone binary.

.PARAMETER Method
    Auto (default), Npm, Binary, or Desktop.

.PARAMETER Arch
    x64 (default), arm64, or x64-baseline (older CPUs without AVX2).

.PARAMETER DryRun
    Show what would be downloaded/installed without changing anything.

.PARAMETER Force
    Reinstall/overwrite an existing installation.

.PARAMETER NoPath
    Do not add the binary install folder to the user PATH.

.EXAMPLE
    .\Install-OpenCode.ps1

.EXAMPLE
    .\Install-OpenCode.ps1 -Method Binary -Arch arm64

.EXAMPLE
    .\Install-OpenCode.ps1 -Method Npm

.NOTES
    Docs: https://opencode.ai/docs/
    CLI package: @opencode/cli
#>
[CmdletBinding()]
param(
    [ValidateSet('Auto', 'Npm', 'Binary', 'Desktop')]
    [string]$Method = 'Auto',

    [ValidateSet('x64', 'arm64', 'x64-baseline')]
    [string]$Arch,

    [switch]$DryRun,
    [switch]$Force,
    [switch]$NoPath,

    [string]$LogPath = (Join-Path ([Environment]::GetFolderPath('Desktop')) ("opencode-install-{0:yyyyMMdd-HHmmss}.log" -f (Get-Date)))
)

$ErrorActionPreference = 'Stop'

# ------------------------------------------------------------------ logging
$logDir = Split-Path -Parent $LogPath
if ($logDir -and -not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
if (Test-Path $LogPath) { Remove-Item $LogPath -Force -ErrorAction SilentlyContinue }

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '[{0:HH:mm:ss}] [{1}] {2}' -f (Get-Date), $Level, $Message
    switch ($Level) {
        'ERROR' { Write-Host $line -ForegroundColor Red }
        'WARN'  { Write-Host $line -ForegroundColor Yellow }
        'OK'    { Write-Host $line -ForegroundColor Green }
        'STEP'  { Write-Host $line -ForegroundColor Cyan }
        default { Write-Host $line }
    }
    Add-Content -Path $LogPath -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------- arch
if (-not $Arch) {
    $Arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
}

$baseUrl = 'https://opencode.ai/update/api/latest'
$binUrl  = "$baseUrl/cli/opencode/opencode-windows-$Arch.zip"
$deskUrl = "$baseUrl/desktop/opencode/opencode-desktop-win-$Arch.exe"

Write-Log "OpenCode installer | method=$Method arch=$Arch" 'STEP'

function Get-CommandPath([string]$Name) {
    (Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1).Source
}

function Add-UserPath([string]$Directory) {
    if ($NoPath) { Write-Log 'Skipping PATH update (-NoPath).' 'WARN'; return }
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if ($userPath) { $parts = $userPath -split ';' | Where-Object { $_ } }
    if ($parts -notcontains $Directory) {
        $newPath = (@($parts) + $Directory) -join ';'
        [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
        Write-Log "Added to user PATH: $Directory" 'OK'
    } else {
        Write-Log 'Install folder already on user PATH.' 'OK'
    }
    if (($env:Path -split ';') -notcontains $Directory) { $env:Path = "$env:Path;$Directory" }
}

function Install-Binary {
    Write-Log 'Installing standalone binary...' 'STEP'
    $dest = Join-Path $env:LOCALAPPDATA 'Programs\opencode'
    $existing = Join-Path $dest 'opencode.exe'

    if ((Test-Path $existing) -and -not $Force) {
        Write-Log "OpenCode already present at $existing (use -Force to reinstall)." 'OK'
        Add-UserPath $dest
        return $existing
    }

    if ($DryRun) {
        Write-Log "[dry-run] Would download $binUrl and extract to $dest" 'WARN'
        return $null
    }

    $zip = Join-Path $env:TEMP "opencode-windows-$Arch.zip"
    Write-Log "Downloading $binUrl"
    Invoke-WebRequest -Uri $binUrl -OutFile $zip -UseBasicParsing
    $sizeMB = [math]::Round((Get-Item $zip).Length / 1MB, 1)
    Write-Log "Downloaded $sizeMB MB" 'OK'

    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Expand-Archive -Path $zip -DestinationPath $dest -Force
    Remove-Item $zip -Force -ErrorAction SilentlyContinue

    $exe = Get-ChildItem $dest -Recurse -Filter 'opencode.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $exe) { throw "opencode.exe not found after extracting to $dest" }

    # Flatten if the archive nested the binary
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

    # Refresh PATH from the registry for this session
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = (@($machinePath, $userPath) | Where-Object { $_ }) -join ';'

    return [bool](Get-CommandPath 'npm')
}

function Install-Npm {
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

function Install-Desktop {
    Write-Log 'Downloading OpenCode Desktop...' 'STEP'
    $downloads = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'
    if (-not (Test-Path $downloads)) { New-Item -ItemType Directory -Path $downloads -Force | Out-Null }
    $out = Join-Path $downloads "opencode-desktop-win-$Arch.exe"

    if ($DryRun) { Write-Log "[dry-run] Would download $deskUrl to $out and launch it" 'WARN'; return $null }

    Invoke-WebRequest -Uri $deskUrl -OutFile $out -UseBasicParsing
    Write-Log "Saved installer: $out" 'OK'
    Write-Log 'Launching desktop installer (follow its prompts)...' 'WARN'
    Start-Process -FilePath $out
    return $out
}

# -------------------------------------------------------------------- run
$result = $null
switch ($Method) {
    'Binary'  { $result = Install-Binary }
    'Npm'     { $result = Install-Npm }
    'Desktop' { $result = Install-Desktop }
    'Auto' {
        if (Get-CommandPath 'npm') {
            Write-Log 'npm detected -> using npm method.' 'INFO'
            $result = Install-Npm
        } else {
            Write-Log 'npm not found -> using standalone binary.' 'INFO'
            $result = Install-Binary
        }
    }
}

# --------------------------------------------------------------- verify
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
            Write-Log "Installed, but could not run --version: $($_.Exception.Message)" 'WARN'
        }
    } else {
        Write-Log 'Could not verify the opencode command. You may need to open a new terminal.' 'WARN'
    }
}

Write-Log 'Done. Start OpenCode with: opencode' 'STEP'
Write-Log 'Then run /connect inside the TUI to add a provider.' 'INFO'
Write-Log "Log: $LogPath" 'INFO'
