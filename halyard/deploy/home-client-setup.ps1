# Points an installed Halyard VPN app at your own home server.
# Run in an administrator PowerShell, in the folder holding halyard.json and
# ca.pem from home-server.sh:
#   powershell -ExecutionPolicy Bypass -File .\home-client-setup.ps1
#
# Copies both files to C:\ProgramData\Halyard (readable by everyone, writable
# only by SYSTEM and Administrators) and restarts the Halyard service. The
# service ignores a halyard.json that is not owned by SYSTEM or
# Administrators, so this script sets the owner explicitly.
$ErrorActionPreference = "Stop"

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw "Run this from an administrator PowerShell." }
if (-not (Get-Service HalyardDaemon -ErrorAction SilentlyContinue)) { throw "Install Halyard VPN first." }

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfg = Get-Content (Join-Path $here "halyard.json") -Raw | ConvertFrom-Json
if ($cfg.controlURL -notmatch '^https://') { throw "controlURL in halyard.json must start with https://" }
if (-not $cfg.pinnedKeys -or $cfg.pinnedKeys.Count -lt 1) { throw "halyard.json has no pinnedKeys" }
$ca = Join-Path $here "ca.pem"
if (-not (Select-String -Path $ca -Pattern "BEGIN CERTIFICATE" -Quiet)) { throw "ca.pem is not a certificate" }

# Show the CA fingerprint: compare it with the one home-server.sh printed.
$cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2($ca)
$fp = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($cert.RawData)).Replace("-", ":")
Write-Host "CA: $($cert.Subject)"
Write-Host "SHA-256 fingerprint: $fp"
$ok = Read-Host "Does this match the fingerprint shown on your server? (y/N)"
if ($ok -ne "y") { throw "Stopped: fingerprint not confirmed." }

$dir = Join-Path $env:ProgramData "Halyard"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
foreach ($f in "halyard.json", "ca.pem") {
  $dst = Join-Path $dir $f
  # Delete first: an overwritten file keeps its old owner.
  if (Test-Path $dst) { Remove-Item $dst -Force }
  Copy-Item (Join-Path $here $f) $dst
  icacls $dst /setowner "*S-1-5-32-544" | Out-Null   # BUILTIN\Administrators
  icacls $dst /inheritance:r /grant:r "*S-1-5-18:F" "*S-1-5-32-544:F" "*S-1-5-32-545:R" | Out-Null
}

Restart-Service HalyardDaemon
Start-Sleep 2
Write-Host "Halyard now uses $($cfg.controlURL). Open the app and log in with your account number."
