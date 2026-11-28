<#
.SYNOPSIS
    Runs the Windows setup scripts automatically at logon.

.DESCRIPTION
    Orchestrator used by the "OpenCode-PC-Setup" scheduled task (see
    Install-StartupTasks.ps1). Each step is idempotent and can be skipped.

      1. Set the desktop wallpaper          (every logon)
      2. Install OpenCode if missing        (every logon, only when absent)
      3. Run Cleanup-Workstation.ps1        (once per machine, marker file)

    The destructive cleanup step is intentionally limited to a single run.
    Use -CleanupEveryBoot to force it on every logon instead.

.PARAMETER SkipWallpaper
    Do not change the wallpaper.

.PARAMETER SkipOpenCode
    Do not check/install OpenCode.

.PARAMETER SkipCleanup
    Do not run the workstation cleanup.

.PARAMETER CleanupEveryBoot
    Run Cleanup-Workstation.ps1 on every logon instead of once.

.PARAMETER KeepPythonVersion
    Passed to Cleanup-Workstation.ps1 (default 3.15).

.PARAMETER SkipEdge
    Passed to Cleanup-Workstation.ps1 (keep Edge).

.EXAMPLE
    .\Startup.ps1

.EXAMPLE
    .\Startup.ps1 -SkipCleanup
#>
[CmdletBinding()]
param(
    [switch]$SkipWallpaper,
    [switch]$SkipOpenCode,
    [switch]$SkipCleanup,
    [switch]$CleanupEveryBoot,
    [string]$KeepPythonVersion = '3.15',
    [switch]$SkipEdge
)

$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSCommandPath

$stateDir = Join-Path $env:LOCALAPPDATA 'opencode-setup'
if (-not (Test-Path $stateDir)) { New-Item -ItemType Directory -Path $stateDir -Force | Out-Null }
$logPath = Join-Path $stateDir 'startup.log'
$marker  = Join-Path $stateDir 'cleanup.done'

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '[{0:yyyy-MM-dd HH:mm:ss}] [{1}] {2}' -f (Get-Date), $Level, $Message
    Write-Host $line
    Add-Content -Path $logPath -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
}

Write-Log '=== Startup run begin ===' 'STEP'

# ------------------------------------------------------------- 1. wallpaper
if ($SkipWallpaper) {
    Write-Log 'Wallpaper: skipped (-SkipWallpaper).' 'WARN'
} else {
    $script = Join-Path $root 'Set-WaifuWallpaper.ps1'
    if (Test-Path $script) {
        try {
            & $script *>&1 | Where-Object { $_ -is [string] } | ForEach-Object { Write-Log "  $_" }
            Write-Log 'Wallpaper: applied.' 'OK'
        } catch {
            Write-Log "Wallpaper failed: $($_.Exception.Message)" 'ERROR'
        }
    } else {
        Write-Log "Wallpaper script not found: $script" 'WARN'
    }
}

# -------------------------------------------------------------- 2. opencode
if ($SkipOpenCode) {
    Write-Log 'OpenCode: skipped (-SkipOpenCode).' 'WARN'
} else {
    $hasCommand = [bool](Get-Command opencode -ErrorAction SilentlyContinue)
    $hasBinary  = Test-Path (Join-Path $env:LOCALAPPDATA 'Programs\opencode\opencode.exe')
    if ($hasCommand -or $hasBinary) {
        Write-Log 'OpenCode: already installed.' 'OK'
    } else {
        $script = Join-Path $root 'Install-OpenCode.ps1'
        if (Test-Path $script) {
            try {
                & $script *>&1 | Where-Object { $_ -is [string] } | ForEach-Object { Write-Log "  $_" }
                Write-Log 'OpenCode: installed.' 'OK'
            } catch {
                Write-Log "OpenCode install failed: $($_.Exception.Message)" 'ERROR'
            }
        } else {
            Write-Log "OpenCode script not found: $script" 'WARN'
        }
    }
}

# --------------------------------------------------------------- 3. cleanup
if ($SkipCleanup) {
    Write-Log 'Cleanup: skipped (-SkipCleanup).' 'WARN'
} elseif (-not $CleanupEveryBoot -and (Test-Path $marker)) {
    Write-Log 'Cleanup: already completed previously (marker exists).' 'OK'
} else {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        Write-Log 'Cleanup: requires Administrator; skipped (task must run with highest privileges).' 'WARN'
    } else {
        $script = Join-Path $root 'Cleanup-Workstation.ps1'
        if (Test-Path $script) {
            try {
                $cleanupArgs = @('-Force', '-KeepPythonVersion', $KeepPythonVersion)
                if ($SkipEdge) { $cleanupArgs += '-SkipEdge' }
                & $script @cleanupArgs *>&1 | Where-Object { $_ -is [string] } | ForEach-Object { Write-Log "  $_" }
                Set-Content -Path $marker -Value ("Completed {0:o}" -f (Get-Date)) -Encoding UTF8
                Write-Log 'Cleanup: completed (marker written).' 'OK'
            } catch {
                Write-Log "Cleanup failed: $($_.Exception.Message)" 'ERROR'
            }
        } else {
            Write-Log "Cleanup script not found: $script" 'WARN'
        }
    }
}

Write-Log '=== Startup run end ===' 'STEP'
