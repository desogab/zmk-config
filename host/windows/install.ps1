<#
Install corne-display-follow as a per-user logon Scheduled Task (no admin needed).
Usage:  powershell -ExecutionPolicy Bypass -File .\install.ps1 [-Map "P2719H=15,S2421HGF=17"]
Remove: Unregister-ScheduledTask -TaskName corne-display-follow -Confirm:$false
#>
param([string]$Map = "P2719H=15,S2421HGF=17")

$ErrorActionPreference = 'Stop'
$taskName = 'corne-display-follow'
$installDir = "$env:LOCALAPPDATA\corne-display-follow"
$script = Join-Path $installDir 'corne-display-follow.ps1'

New-Item -ItemType Directory -Force -Path $installDir | Out-Null
Copy-Item -Force (Join-Path $PSScriptRoot 'corne-display-follow.ps1') $script

$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`" -Map `"$Map`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited

Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
# Unregistering does not end a running instance; it would keep the F18 hotkey.
Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
    Where-Object { $_.CommandLine -like '*corne-display-follow.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal | Out-Null
Start-ScheduledTask -TaskName $taskName

Write-Host "installed $taskName (rules: $Map); log: $installDir\corne-display-follow.log"
