<#
.SYNOPSIS
    Registers (or removes) the logon task that runs Startup.ps1 automatically.

.DESCRIPTION
    Creates a Scheduled Task named "OpenCode-PC-Setup" that runs at logon with the
    highest privileges, so Startup.ps1 can apply the wallpaper, install OpenCode and
    run the one-time cleanup without a UAC prompt.

    Registration requires Administrator rights; the script self-elevates.

.PARAMETER Uninstall
    Remove the scheduled task instead of creating it.

.PARAMETER RunNow
    Start the task immediately after registering it.

.PARAMETER DelaySeconds
    Random delay before the task runs at logon. Default: 30

.PARAMETER CleanupEveryBoot
    Pass -CleanupEveryBoot to Startup.ps1 (cleanup on every logon).

.PARAMETER SkipEdge
    Pass -SkipEdge to Startup.ps1 (keep Edge during cleanup).

.PARAMETER KeepPythonVersion
    Python major.minor to keep during cleanup. Default: 3.15

.PARAMETER TaskName
    Scheduled task name. Default: OpenCode-PC-Setup

.EXAMPLE
    .\Install-StartupTasks.ps1

.EXAMPLE
    .\Install-StartupTasks.ps1 -RunNow

.EXAMPLE
    .\Install-StartupTasks.ps1 -Uninstall

.EXAMPLE
    .\Install-StartupTasks.ps1 -SkipEdge -KeepPythonVersion 3.13
#>
[CmdletBinding()]
param(
    [switch]$Uninstall,
    [switch]$RunNow,
    [int]$DelaySeconds = 30,
    [switch]$CleanupEveryBoot,
    [switch]$SkipEdge,
    [string]$KeepPythonVersion = '3.15',
    [string]$TaskName = 'OpenCode-PC-Setup'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSCommandPath

function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

# --------------------------------------------------------------- self-elevate
if (-not (Test-Admin)) {
    Write-Host 'Administrator rights are required. Relaunching elevated...' -ForegroundColor Yellow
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

# ------------------------------------------------------------------ uninstall
if ($Uninstall) {
    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $existing) {
        Write-Host "Task '$TaskName' is not registered." -ForegroundColor Yellow
        return
    }
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host "Removed scheduled task '$TaskName'." -ForegroundColor Green
    return
}

# ------------------------------------------------------------------- install
$startupScript = Join-Path $root 'Startup.ps1'
if (-not (Test-Path $startupScript)) {
    throw "Startup.ps1 not found next to this script: $startupScript"
}

$psArgs = @(
    '-NoProfile',
    '-ExecutionPolicy', 'Bypass',
    '-WindowStyle', 'Hidden',
    '-File', "`"$startupScript`"",
    '-KeepPythonVersion', $KeepPythonVersion
)
if ($SkipEdge)        { $psArgs += '-SkipEdge' }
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

Write-Host "Registered scheduled task '$TaskName' (runs at logon, highest privileges)." -ForegroundColor Green
Write-Host "  User:    $user"
Write-Host "  Script:  $startupScript"
Write-Host "  Delay:   $DelaySeconds s"

if ($RunNow) {
    Start-ScheduledTask -TaskName $TaskName
    Write-Host "Started '$TaskName' now." -ForegroundColor Green
}

Get-ScheduledTask -TaskName $TaskName |
    Select-Object TaskName, State, @{n = 'Trigger'; e = { $_.Triggers.CimClass.CimClassName } } |
    Format-List
