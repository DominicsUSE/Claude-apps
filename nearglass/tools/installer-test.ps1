# Installs, upgrades and removes the real installer, and checks what is left. For test machines only.
param([Parameter(Mandatory)] [string]$Setup, [Parameter(Mandatory)] [string]$Version)
$ErrorActionPreference = 'Stop'
$failures = @()
function Check($name, $ok, $detail = '') {
  Write-Host "$(if ($ok) { 'ok  ' } else { 'FAIL' }) $name $detail"
  if (-not $ok) { $script:failures += $name }
}
function Run($file, $arguments) {
  $p = Start-Process $file $arguments -PassThru; $null = $p.Handle
  if (-not $p.WaitForExit(90000)) { throw "$file did not finish" }
  $p.ExitCode
}
$folder = "$env:ProgramFiles\Nearglass"; $exe = "$folder\nearglass.exe"
$start = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Nearglass.lnk"
$desktop = "$env:PUBLIC\Desktop\Nearglass.lnk"
$entry = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{6E0B7C1E-3F0C-4B53-9D53-6B3B0F0A7C52}_is1'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
function Rules { @(Get-NetFirewallApplicationFilter -Program $exe -ErrorAction SilentlyContinue | Get-NetFirewallRule) }
$quiet = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'

Check 'installs' ((Run $Setup $quiet) -eq 0)
Check 'Start menu and desktop shortcuts' ((Test-Path $start) -and (Test-Path $desktop))
Check 'listed in Windows with its version' ((Get-ItemProperty $entry).DisplayVersion -eq $Version)
$info = (Get-Item $exe).VersionInfo
Check 'the program carries its version' ("$($info.ProductName) $($info.ProductVersion)" -like "Nearglass $Version*") $info.ProductVersion
Check 'one firewall rule, private networks only' ((Rules).Count -eq 1 -and (Rules)[0].Profile -eq 'Private')

Remove-Item "$env:LOCALAPPDATA\Nearglass" -Recurse -ErrorAction SilentlyContinue
$app = Start-Process $start -PassThru
Start-Sleep 3
$running = Get-Process nearglass -ErrorAction SilentlyContinue
Check 'opens from the Start menu' ($null -ne $running -and $running.Path -eq $exe)
Check 'installing over a running copy works' ((Run $Setup $quiet) -eq 0)
Check 'still one firewall rule' ((Rules).Count -eq 1)
if (-not (Get-Process nearglass -ErrorAction SilentlyContinue)) { Start-Process $exe; Start-Sleep 2 }
New-Item $run -Force -ErrorAction SilentlyContinue | Out-Null
Set-ItemProperty $run Nearglass "`"$exe`" --background"

Check 'uninstalls while running' ((Run "$folder\unins000.exe" $quiet) -eq 0)
$until = (Get-Date).AddSeconds(20)
while ((Test-Path $folder) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 200 }
Check 'nothing keeps running' (-not (Get-Process nearglass -ErrorAction SilentlyContinue))
Check 'program folder is gone' (-not (Test-Path $folder))
Check 'shortcuts are gone' (-not (Test-Path $start) -and -not (Test-Path $desktop))
Check 'firewall rule is gone' ((Rules).Count -eq 0)
Check 'saved data is gone' (-not (Test-Path "$env:LOCALAPPDATA\Nearglass"))
Check 'no longer opens with Windows' ($null -eq (Get-ItemProperty $run).Nearglass)
Check 'no longer listed in Windows' (-not (Test-Path $entry))
if ($failures) { throw "$($failures.Count) checks failed: $($failures -join '; ')" }
