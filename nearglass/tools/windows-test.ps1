# Drives the real app on a real Windows desktop with the test sender, takes screenshots and
# checks the app's own log. The sender stands in for an iPhone; it is not one.
param([Parameter(Mandatory)] [string]$Bin, [Parameter(Mandatory)] [string]$Shots)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Shots | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class Win {
  [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rt, B; }
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowW(string c, IntPtr t);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int t, uint f);
  [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern IntPtr SendMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern IntPtr GetWindowLongPtrW(IntPtr h, int n);
  public static bool OnTop(IntPtr h) { return (GetWindowLongPtrW(h, -20).ToInt64() & 8) != 0; }
  public static string Title(IntPtr h) { var s = new StringBuilder(200); GetWindowTextW(h, s, 200); return s.ToString(); }
}
'@
$data = "$env:LOCALAPPDATA\Nearglass"
$log = "$data\log.txt"
$failures = @()
function Check($name, $ok, $detail = '') {
  # Write-Host, because plain output would become part of the calling function's result.
  Write-Host "$(if ($ok) { 'ok  ' } else { 'FAIL' }) $name $detail"
  if (-not $ok) { $script:failures += $name }
}
function Read-Log {
  if (-not (Test-Path $log)) { return '' }
  $f = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite,Delete')
  try { (New-Object IO.StreamReader $f).ReadToEnd() } finally { $f.Dispose() }
}
function Wait-For($what, [scriptblock]$test, $seconds = 15) {
  $until = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $until) { if (& $test) { return $true }; Start-Sleep -Milliseconds 50 }
  Check $what $false 'timed out'; $false
}
function Shot($name) {
  $r = New-Object Win+R; [Win]::GetWindowRect($script:w, [ref]$r) | Out-Null
  $b = New-Object Drawing.Bitmap ($r.Rt - $r.L), ($r.B - $r.T)
  $g = [Drawing.Graphics]::FromImage($b); $g.CopyFromScreen($r.L, $r.T, 0, 0, $b.Size)
  $b.Save("$Shots\$name.png"); $g.Dispose(); $b
}
# If the script itself stops early, leave enough behind to see why.
trap {
  $s = [Windows.Forms.Screen]::PrimaryScreen.Bounds
  $b = New-Object Drawing.Bitmap $s.Width, $s.Height
  $g = [Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size); $b.Save("$Shots\stopped-here.png")
  Write-Host "--- log so far ---`n$(Read-Log)"
  break
}
# WM_KEYDOWN straight to the window, so another window with focus cannot swallow it.
function Key([int]$code) { [Win]::PostMessageW($script:w, 0x100, [IntPtr]$code, [IntPtr]0) | Out-Null }
# A click at a place in the window. The runner's desktop has no scaling, so these are pixels.
function Click([int]$x, [int]$y) {
  $at = [IntPtr](($y -shl 16) -bor $x)
  [Win]::PostMessageW($script:w, 0x201, [IntPtr]1, $at) | Out-Null
  [Win]::PostMessageW($script:w, 0x202, [IntPtr]0, $at) | Out-Null
  Start-Sleep -Milliseconds 350
}
# The settings page of the default 900 x 680 window. Sections are listed at the left.
$sections = [ordered]@{ general = 82; connection = 122; video = 162; appearance = 202; privacy = 242 }
function Open-Settings { Click 850 658 }
function Section($name) { Click 98 $sections[$name] }
function Switch-Row([int]$row) { Click 400 (89 + 54 * $row) }
function Saved { [IO.File]::ReadAllText("$data\settings.txt") }
function Theme([int]$light) {
  $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
  New-Item $k -Force -ErrorAction SilentlyContinue | Out-Null
  Set-ItemProperty $k AppsUseLightTheme $light -Type DWord
  # Sent, not posted: Windows refuses to post WM_SETTINGCHANGE.
  if ($script:w) { [Win]::SendMessageW($script:w, 0x1A, [IntPtr]0, [IntPtr]0) | Out-Null; Start-Sleep -Milliseconds 400 }
}
function Port { [int]([regex]::Matches((Read-Log), 'on port (\d+)') | Select-Object -Last 1).Groups[1].Value }
# How many of 150 captures of one pixel column show a half-drawn frame, as judged by $broken.
function Torn([int]$x, [int]$y, [int]$height, [scriptblock]$broken) {
  $r = New-Object Win+R; [Win]::GetWindowRect($script:w, [ref]$r) | Out-Null
  $b = New-Object Drawing.Bitmap 1, $height; $g = [Drawing.Graphics]::FromImage($b); $torn = 0
  foreach ($i in 1..150) {
    $g.CopyFromScreen($r.L + $x, $r.T + $y, 0, 0, $b.Size)
    if (& $broken $b) { $torn++ }
    Start-Sleep -Milliseconds 23
  }
  $g.Dispose(); $b.Dispose(); $torn
}
function Open-Session($seconds) {
  $p = Start-Process "$Bin\nearglass-testsender.exe" "127.0.0.1:$(Port) $seconds" -PassThru -NoNewWindow
  $null = $p.Handle
  if (Wait-For 'the app asks before showing a phone' { [Win]::Title($script:w) -like '*wants to show*' }) {
    Start-Sleep -Milliseconds 150
  }
  $p
}

Theme 0
if ($env:CI) {
  # A first run, except that two iPhones are already remembered.
  Remove-Item $data -Recurse -ErrorAction SilentlyContinue
  New-Item -ItemType Directory -Force $data | Out-Null
  $key = [Convert]::ToBase64String([byte[]](1..32))
  $phone = { param($id, $name, $days) "<key>$id</key><dict><key>key</key><data>$key</data><key>name</key><string>$name</string><key>lastUsed</key><date>$((Get-Date).ToUniversalTime().AddDays(-$days).ToString('yyyy-MM-ddTHH:mm:ssZ'))</date></dict>" }
  Set-Content "$data\identity.plist" "<?xml version=`"1.0`" encoding=`"UTF-8`"?><plist version=`"1.0`"><dict><key>key</key><data>$key</data><key>deviceId</key><string>02:00:00:00:00:01</string><key>pairingId</key><string>00000000-0000-0000-0000-000000000001</string><key>trusted</key><dict>$(& $phone 'a' 'Kitchen iPhone' 0)$(& $phone 'b' 'Old iPhone' 12)</dict></dict></plist>"
  Get-NetConnectionProfile | Set-NetConnectionProfile -NetworkCategory Private
}
$started = Get-Date
$app = Start-Process "$Bin\nearglass.exe" -PassThru
$null = Wait-For 'window opens' { $script:w = [Win]::FindWindowW('NearglassWindow', [IntPtr]::Zero); $script:w -ne [IntPtr]::Zero }
"window after $([int]((Get-Date) - $started).TotalMilliseconds) ms"
[Win]::SetWindowPos($w, [IntPtr](-1), 20, 20, 0, 0, 1) | Out-Null   # keep in front for screenshots
Start-Sleep 1
if ($env:CI) {
  (Shot '0-welcome').Dispose()
  Check 'nothing listens before the first start' ((Read-Log) -notmatch 'on port')
  Key 0x09; Start-Sleep -Milliseconds 150; Key 0x0D
}
$null = Wait-For 'receiver starts' { (Read-Log) -match 'on port \d+' }
Start-Sleep 1
(Shot '1-ready-dark').Dispose()
Theme 1; $light = Shot '2-ready-light'
Check 'follows the light theme' ($light.GetPixel(100, 100).GetBrightness() -gt 0.8)
Check 'the title bar follows too' ($light.GetPixel(400, 12).GetBrightness() -gt 0.8) $light.GetPixel(400, 12)
$light.Dispose(); Theme 0

$before = (Get-Process -Id $app.Id).TotalProcessorTime; Start-Sleep 8
$idle = ((Get-Process -Id $app.Id).TotalProcessorTime - $before).TotalMilliseconds / 80
Check 'almost no processor use while waiting' ($idle -lt 1) ("{0:n2} % of one core" -f $idle)

# The app explains when the firewall hides it, and its own command opens it again. Changes
# firewall rules, so only on test machines.
if ($env:CI) {
  $exe = (Resolve-Path "$Bin\nearglass.exe").Path
  function Rules { @(Get-NetFirewallApplicationFilter -Program $exe -ErrorAction SilentlyContinue | Get-NetFirewallRule) }
  Set-NetFirewallProfile -All -Enabled True
  Rules | Remove-NetFirewallRule
  New-NetFirewallRule -DisplayName NearglassTest -Direction Inbound -Program $exe -Action Block | Out-Null
  if (Wait-For 'app notices a blocking firewall' { (Read-Log) -match 'find: false, connect: false' }) {
    Start-Sleep -Milliseconds 400; (Shot '2-firewall').Dispose(); Check 'app notices a blocking firewall' $true
  }
  $fix = Start-Process $exe '--allow-firewall' -PassThru; $null = $fix.Handle; $fix.WaitForExit(20000) | Out-Null
  $rules = Rules
  $where = $rules | Get-NetFirewallAddressFilter
  Check 'one narrow rule replaces the blocking one' ($fix.ExitCode -eq 0 -and $rules.Count -eq 1 -and "$($rules[0].Action) $($rules[0].Profile) $($where.RemoteAddress)" -eq 'Allow Private LocalSubnet') "$($rules.Count) rules, $($rules.Action) $($rules.Profile) $($where.RemoteAddress)"
  if (Wait-For 'app notices the firewall opening' { ((Read-Log) -split "`n" -match 'firewall lets')[-1] -match 'find: true, connect: true' }) {
    Check 'app notices the firewall opening' $true
  }

  # A network that Windows calls public, as a new phone hotspot is, and the button that changes it.
  Get-NetConnectionProfile | Set-NetConnectionProfile -NetworkCategory Public
  Start-Sleep 7; (Shot '2-public').Dispose()
  Check 'the app says that a public network is in the way' ([Win]::Title($w) -eq 'Nearglass' -and ((Read-Log) -split "`n" -match 'firewall lets')[-1] -match 'networks: 0 private')
  Click 223 447
  $null = Wait-For 'the button makes the network private' { -not (Get-NetConnectionProfile | Where-Object NetworkCategory -eq Public) } 20
  Start-Sleep 7; (Shot '2-public-fixed').Dispose()
  $rules = Rules
  Check 'one click opens the way' (-not (Get-NetConnectionProfile | Where-Object NetworkCategory -eq Public) -and $rules.Count -eq 1 -and ((Read-Log) -split "`n" -match 'firewall lets')[-1] -match 'find: true, connect: true; networks: [1-9]\d* private, 0 public')

  # Every settings page in both themes.
  Open-Settings
  foreach ($name in $sections.Keys) { Section $name; (Shot "s-$name-dark").Dispose() }
  Section appearance; Click 400 120   # Light
  Check 'the chosen theme is saved' ((Saved) -match 'appearance=light')
  foreach ($name in $sections.Keys) { Section $name; (Shot "s-$name-light").Dispose() }
  Section appearance; Click 400 82    # Same as Windows

  Section privacy; Click 744 172
  $left = [IO.File]::ReadAllText("$data\identity.plist")
  Check 'forgetting removes exactly that iPhone' ($left -notmatch 'Kitchen' -and $left -match 'Old iPhone')

  $run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
  Section general; Switch-Row 0
  Check 'opens with Windows when asked' ((Get-ItemProperty $run).Nearglass -eq "`"$exe`" --background")
  Switch-Row 0
  Check 'and stops doing so' ($null -eq (Get-ItemProperty $run).Nearglass)

  Section connection; Switch-Row 0
  $null = Wait-For 'receiving stops' { (Read-Log) -match 'stopped receiving' }
  $refused = try { (New-Object Net.Sockets.TcpClient '127.0.0.1', (Port)).Dispose(); $false } catch { $true }
  Check 'nothing listens while receiving is off' $refused
  $count = [regex]::Matches((Read-Log), 'on port').Count
  Switch-Row 0
  $null = Wait-For 'receiving starts again' { [regex]::Matches((Read-Log), 'on port').Count -gt $count }

  # In the notification area: closing hides, opening again shows the same copy.
  Section general; Switch-Row 2
  [Win]::PostMessageW($w, 0x10, [IntPtr]0, [IntPtr]0) | Out-Null; Start-Sleep -Milliseconds 600
  Check 'closing hides the window and keeps running' (-not $app.HasExited -and -not [Win]::IsWindowVisible($w))
  Start-Process "$Bin\nearglass.exe" -Wait
  Check 'opening again shows it' ([Win]::IsWindowVisible($w) -and @(Get-Process nearglass).Count -eq 1)
  Switch-Row 2; Key 0x1B; Start-Sleep -Milliseconds 300
  Check 'the notification setting is saved' ((Saved) -match 'tray=false')
}

# Declining keeps the picture away.
$p = Open-Session 5
(Shot '3-ask').Dispose()
Key 0x1B; $p.WaitForExit(15000) | Out-Null
Check 'declined phone is turned away' ($p.ExitCode -ne 0 -and (Read-Log) -notmatch 'first picture')

# Choosing the computer again while the first question is still open.
$first = Open-Session 3
Start-Sleep 1
$again = Start-Process "$Bin\nearglass-testsender.exe" "127.0.0.1:$(Port) 3" -PassThru -NoNewWindow; $null = $again.Handle
if (Wait-For 'the old question is withdrawn' { (Read-Log) -match 'the phone stopped waiting' }) {
  $null = Wait-For 'the app asks again' { [Win]::Title($script:w) -like '*wants to show*' }
  Start-Sleep -Milliseconds 300
  Key 0x09; Start-Sleep -Milliseconds 200; Key 0x0D
}
$first.WaitForExit(20000) | Out-Null; $again.WaitForExit(20000) | Out-Null
Check 'a second try works while the first question is open' ($first.ExitCode -ne 0 -and $again.ExitCode -eq 0) "exits $($first.ExitCode) and $($again.ExitCode)"
$null = Wait-For 'returns to the ready screen' { [Win]::Title($script:w) -eq 'Nearglass' }

# A question whose phone has left.
$p = Open-Session 3
$p.Kill(); $gone = Get-Date
if (Wait-For 'the question leaves with the phone' { [Win]::Title($script:w) -eq 'Nearglass' } 5) {
  Check 'the question leaves with the phone' $true "$([int]((Get-Date) - $gone).TotalMilliseconds) ms"
}
(Shot '3-stopped-waiting').Dispose()

# A full session: picture, rotation, statistics, full screen.
$p = Open-Session 32
Key 0x09; Start-Sleep -Milliseconds 200; Key 0x0D
$null = Wait-For 'picture appears' { [Win]::Title($script:w) -like 'Test iPhone*' }
Start-Sleep -Milliseconds 700
$shot = Shot '4-portrait'
# The clip is six bars of pure colour. Compression moves each a little.
$found = @{}
for ($x = 0; $x -lt $shot.Width; $x += 6) {
  $c = $shot.GetPixel($x, 340)
  $key = -join ($c.R, $c.G, $c.B | ForEach-Object { if ($_ -gt 245) { '1' } elseif ($_ -lt 10) { '0' } else { '-' } })
  $found[$key] = 1
}
$bars = '100', '010', '110', '001', '101', '011' | Where-Object { $found[$_] }
Check 'the picture has its six colours' ($bars.Count -eq 6) "$($bars -join ' ')"
$shot.Dispose()
Start-Sleep -Milliseconds 1700
(Shot '5-landscape').Dispose()
$toolbar = [Drawing.Color]::FromArgb(0x23, 0x26, 0x29).ToArgb()
$torn = Torn 300 34 38 { param($b) 0..37 | Where-Object { $b.GetPixel(0, $_).ToArgb() -ne $toolbar } }
Check 'frames are fully drawn' ($torn -le 1) "$torn of 150 captures incomplete"
Key 0x72; Start-Sleep -Milliseconds 1200; (Shot '6-statistics').Dispose(); Key 0x72
Key 0x7A; Start-Sleep -Milliseconds 900
$r = New-Object Win+R; [Win]::GetWindowRect($w, [ref]$r) | Out-Null
$screen = [Windows.Forms.Screen]::PrimaryScreen.Bounds
Check 'full screen covers the monitor' (($r.Rt - $r.L) -eq $screen.Width -and ($r.B - $r.T) -eq $screen.Height)
(Shot '7-fullscreen').Dispose()
# An upright picture reaches top and bottom, a sideways one neither. Only a broken frame has one end.
$torn = Torn 423 1 700 { param($b) ($b.GetPixel(0, 0).GetBrightness() -lt 0.1) -ne ($b.GetPixel(0, 699).GetBrightness() -lt 0.1) }
Check 'full screen frames are fully drawn' ($torn -le 1) "$torn of 150 captures incomplete"
Key 0x1B; Start-Sleep -Milliseconds 500
[Win]::GetWindowRect($w, [ref]$r) | Out-Null
Check 'Esc restores the window' (($r.Rt - $r.L) -lt $screen.Width)
$p.WaitForExit(45000) | Out-Null
Check 'sender finished normally' ($p.ExitCode -eq 0) "exit $($p.ExitCode)"
$null = Wait-For 'returns to the ready screen' { [Win]::Title($script:w) -eq 'Nearglass' }

# Repeated sessions must not pile up memory or handles.
function Usage { $q = Get-Process -Id $app.Id; [pscustomobject]@{ MB = [int]($q.PrivateMemorySize64 / 1MB); Handles = $q.HandleCount; Threads = $q.Threads.Count } }
$marks = @()
foreach ($i in 1..8) {
  $p = Open-Session 2
  Key 0x09; Start-Sleep -Milliseconds 150; Key 0x0D
  $p.WaitForExit(20000) | Out-Null
  $null = Wait-For "session $i ends" { [Win]::Title($script:w) -eq 'Nearglass' }
  Start-Sleep -Milliseconds 400; $marks += Usage
}
$marks | Format-Table | Out-String
Check 'memory stays level over sessions 3 to 8' ($marks[7].MB - $marks[2].MB -lt 25)
Check 'handles stay level over sessions 3 to 8' ($marks[7].Handles - $marks[2].Handles -lt 40)
Check 'threads stay level over sessions 3 to 8' ($marks[7].Threads - $marks[2].Threads -lt 6)

# The settings for a connected iPhone, and one long session.
if ($env:CI) {
  function Video-Switches { Open-Settings; Section video; 2..4 | ForEach-Object { Switch-Row $_ }; Key 0x1B; Start-Sleep -Milliseconds 300 }
  Video-Switches
  Check 'the video settings are saved' ((Saved) -match 'fullscreen_on_connect=true' -and (Saved) -match 'on_top=true' -and (Saved) -match 'stats=true')
  [Win]::SetWindowPos($w, [IntPtr](-2), 0, 0, 0, 0, 3) | Out-Null
  $p = Open-Session 240
  $asked = [Win]::OnTop($w)
  Key 0x09; Start-Sleep -Milliseconds 150; Key 0x0D
  $null = Wait-For 'the long session shows its picture' { [Win]::Title($script:w) -like 'Test iPhone*' }
  Start-Sleep 2
  [Win]::GetWindowRect($w, [ref]$r) | Out-Null
  Check 'goes full screen when an iPhone connects' (($r.Rt - $r.L) -eq $screen.Width -and ($r.B - $r.T) -eq $screen.Height)
  Check 'stays above other windows only while an iPhone is shown' ([Win]::OnTop($w) -and -not $asked)
  (Shot '7-connected-settings').Dispose()
  Key 0x1B; Start-Sleep 28
  $early = Usage; Start-Sleep 190; $late = Usage
  Check 'a long session does not grow' ($late.MB - $early.MB -lt 15 -and $late.Handles - $early.Handles -lt 20 -and $late.Threads -le $early.Threads + 2) "$($early.MB) to $($late.MB) MB, $($early.Handles) to $($late.Handles) handles, $($early.Threads) to $($late.Threads) threads in 190 s"
  $p.WaitForExit(60000) | Out-Null
  Check 'the long session ends normally' ($p.ExitCode -eq 0) "exit $($p.ExitCode)"
  $null = Wait-For 'returns to the ready screen' { [Win]::Title($script:w) -eq 'Nearglass' }
  Start-Sleep -Milliseconds 400
  Check 'and is an ordinary window again' (-not [Win]::OnTop($w))
  Video-Switches
  [Win]::SetWindowPos($w, [IntPtr](-1), 0, 0, 0, 0, 3) | Out-Null
}

[Win]::SetWindowPos($w, [IntPtr](-1), 20, 20, 300, 300, 0) | Out-Null; Start-Sleep -Milliseconds 400
(Shot '9-smallest').Dispose()
Click 402 578; (Shot '9-smallest-settings').Dispose(); Key 0x1B

# Closing the window ends the process.
[Win]::PostMessageW($w, 0x10, [IntPtr]0, [IntPtr]0) | Out-Null
Check 'closes cleanly' ($app.WaitForExit(8000) -and $app.ExitCode -eq 0) "exit $($app.ExitCode)"
$text = Read-Log
$decoded = [regex]::Matches($text, 'Skipped for a newer frame: (\d+) of (\d+)')
Check 'every session decoded frames' ($decoded.Count -eq $(if ($env:CI) { 11 } else { 10 }) -and -not ($decoded | Where-Object { [int]$_.Groups[2].Value -lt 100 })) "$($decoded.Count) sessions"
Check 'decoder holds no frames back' ($text -notmatch 'Held inside decoder: [1-9]')
Check 'nothing failed while drawing or decoding' ($text -notmatch 'drawing failed|decoder stopped|unavailable')
Check 'remembers its place' ((Saved) -match 'window=20,20,')
Copy-Item $log "$Shots\log.txt"
"`n--- log ---`n$($text.Substring(0, [Math]::Min(6000, $text.Length)))"
if ($failures) { throw "$($failures.Count) checks failed: $($failures -join '; ')" }
