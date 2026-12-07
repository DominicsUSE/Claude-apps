# Windows reboot test for the persistent kill switch ("always").
#
# Run on a DISPOSABLE Windows VM (it reboots the machine and briefly takes
# it offline), as an administrator, with Halyard installed:
#
#   powershell -ExecutionPolicy Bypass -File windows-reboot-test.ps1 prepare
#
# The script reboots the VM. A scheduled task (SYSTEM, at startup) runs the
# second half, writes C:\HalyardRebootTest\report.md and removes itself.
#
# Status: written for this purpose; NOT YET RUN. GitHub's Windows runners
# cannot reboot, and no Windows VM was available to this work. Do not cite
# results from it until someone has run it and kept the report.
#
# What it can and cannot show: it samples connectivity from a SYSTEM task
# as early as the Task Scheduler starts it, which is AFTER the Base
# Filtering Engine (BFE) has started. Traffic between power-on and BFE start
# is not covered by Halyard's filters (known limitation) and cannot be seen
# from inside the guest: watch it from outside (packet capture on the host's
# virtual switch) if you need to know.
param([Parameter(Mandatory)][ValidateSet("prepare", "after-boot")] [string]$Phase)
$ErrorActionPreference = "Stop"
$dir = "C:\HalyardRebootTest"
$cli = "$env:ProgramFiles\Halyard VPN\resources\daemon\halyard.exe"
$log = "$dir\report.md"
function Say($s) { Add-Content $log $s; Write-Host $s }
function Online { try { $c = New-Object Net.Sockets.TcpClient; $t = $c.ConnectAsync("1.1.1.1", 443); $ok = $t.Wait(1500) -and $c.Connected; $c.Close(); $ok } catch { $false } }
function Result($n, $ok, $what) { Say ("| {0} | {1} | {2} |" -f $n, $(if ($ok) { "PASS" } else { "FAIL" }), $what) }

if ($Phase -eq "prepare") {
  New-Item -ItemType Directory -Force $dir | Out-Null
  Set-Content $log "# Halyard reboot test`n`nVM: $((Get-CimInstance Win32_OperatingSystem).Caption) $((Get-CimInstance Win32_OperatingSystem).Version)`n`n| Step | Result | Check |`n|---|---|---|"
  # 1. The service is installed and running.
  Result 1 ((Get-Service HalyardDaemon).Status -eq "Running") "HalyardDaemon service running"
  # 2. The machine is online before the test.
  Result 2 (Online) "online before the test"
  # 3. Turn the kill switch to 'always'.
  & $cli set killSwitch always | Out-Null
  Result 3 ($LASTEXITCODE -eq 0) "halyard set killSwitch always"
  # 4. Disconnected with 'always': no internet.
  & $cli disconnect | Out-Null; Start-Sleep 2
  Result 4 (-not (Online)) "blocked while disconnected"
  # 5. The persistent filters exist in WFP (not just in Halyard's memory).
  $f = (netsh wfp show filters file=- 2>$null) -join "`n"
  Result 5 ($f -match "Halyard kill switch") "persistent WFP sublayer present (netsh wfp show filters)"
  # 6. Schedule the second half at startup, as SYSTEM.
  $a = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-ExecutionPolicy Bypass -File `"$PSCommandPath`" after-boot"
  Register-ScheduledTask -TaskName HalyardRebootTest -Action $a -Trigger (New-ScheduledTaskTrigger -AtStartup) -User SYSTEM -RunLevel Highest -Force | Out-Null
  Result 6 $true "after-boot task registered"
  # 7. Reboot.
  Say "| 7 | info | rebooting at $(Get-Date -Format o) |"
  Restart-Computer -Force
  exit
}

# ---- after boot ----
$boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
Say "| 8 | info | task started $([int]((Get-Date) - $boot).TotalSeconds) s after boot |"
# 8. From the first sample on, no connection may get out while the service
#    is not yet running (the persistent filters, restored by BFE, hold).
$leaks = 0; $samples = 0; $svcAt = $null
$until = (Get-Date).AddSeconds(90)
while ((Get-Date) -lt $until) {
  $running = (Get-Service HalyardDaemon -ErrorAction SilentlyContinue).Status -eq "Running"
  if ($running -and -not $svcAt) { $svcAt = Get-Date }
  if (Online) { $leaks++ }
  $samples++
  Start-Sleep -Milliseconds 250
}
Result 9 ($leaks -eq 0) "no connection out of the VM in $samples samples over 90 s after boot (kill switch 'always', not connected)"
Result 10 ($null -ne $svcAt) "the service started ($(if ($svcAt) { [int]($svcAt - $boot).TotalSeconds } else { '-' }) s after boot)"
# 11. Filters still present after the reboot.
$f = (netsh wfp show filters file=- 2>$null) -join "`n"
Result 11 ($f -match "Halyard kill switch") "persistent WFP filters present after reboot"
# 12. The service reports blocking (what the app shows).
$st = & $cli status 2>&1 | Out-String
Result 12 ($st -match '"blocking":\s*true') "halyard status reports blocking"
# 13. Turning 'always' off restores the connection.
& $cli set killSwitch on | Out-Null; Start-Sleep 3
Result 13 (Online) "online again after 'always' is turned off"
# 14. Clean up.
Unregister-ScheduledTask -TaskName HalyardRebootTest -Confirm:$false
Result 14 $true "after-boot task removed"
Say "`nNot covered: traffic before BFE starts (measure from the host if needed)."
