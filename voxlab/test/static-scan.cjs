// Scans every file that ships inside the app for network APIs, outside URLs, telemetry,
// update or crash-report code, and embedded secrets. Run: node test/static-scan.cjs
const fs = require('fs'), path = require('path');
const ROOT = path.join(__dirname, '..');
const files = ['main.js', 'preload.js', 'package.json', ...fs.readdirSync(path.join(ROOT, 'app'), { recursive: true }).map((f) => path.join('app', f))]
  .filter((f) => fs.statSync(path.join(ROOT, f)).isFile() && /\.(js|html|css|json|txt)$/.test(f));
const rules = [
  ['network API', /\b(XMLHttpRequest|WebSocket|EventSource|sendBeacon|RTCPeerConnection)\b/],
  ['script import from outside the app', /importScripts\(\s*['"`](?!vendor\/)/],
  ['fetch of a non-local URL', /fetch\(\s*['"`]https?:/],
  ['telemetry / analytics SDK', /(require\(|from\s+|import\(|src=)\s*['"][^'"]*(sentry|mixpanel|amplitude|posthog|datadog|bugsnag|analytics|segment|telemetry)[^'"]*['"]|\bgtag\(|\bga\(\s*['"]send/i],
  ['auto-updater', /\b(autoUpdater|electron-updater|update-electron-app)\b/],
  ['crash reporter', /\bcrashReporter\.start\b/],
  ['remote content', /\bloadURL\(\s*['"`]https?:/],
  ['secret-looking value', /(api[_-]?key|secret[_-]?key|access[_-]?token|password)\s*[:=]\s*['"][A-Za-z0-9_\-]{12,}['"]/i],
];
const urlAllow = /^(https?|wss?|ftp):\/\/\*\/\*$|^https:\/\/(vb-audio\.com|existential\.audio|github\.com|www\.npmjs\.com\/package\/hash-wasm)|^http:\/\/www\.w3\.org\/2000\/svg/;
const findings = [], urls = new Set();
for (const f of files) {
  const text = fs.readFileSync(path.join(ROOT, f), 'utf8');
  for (const [name, re] of rules) if (re.test(text)) findings.push(`${f}: ${name}: ${text.match(re)[0]}`);
  for (const m of text.matchAll(/(?:https?|wss?):\/\/[^\s"'`)<>]+/g)) { urls.add(m[0]); if (!urlAllow.test(m[0])) findings.push(`${f}: unexpected URL ${m[0]}`); }
}
// Native audio helper (voxlab-audio.exe): its source must not touch sockets, HTTP or downloads,
// and the built exe must not import any networking DLL.
const nativeFiles = fs.readdirSync(path.join(ROOT, 'native')).filter((f) => /\.(cpp|h|cjs)$/.test(f)).map((f) => path.join('native', f));
const nativeRules = [
  ['socket / HTTP API in the native helper', /\b(WSAStartup|socket\s*\(|connect\s*\(|WinHttp\w*|Internet(Open|Connect)\w*|URLDownload\w*|HttpSendRequest\w*|getaddrinfo|gethostbyname|curl_)\b/],
  ['file write in the native helper outside offline test mode', /\b(CreateFile[AW]?|_wfopen)\b/],
];
for (const f of nativeFiles) {
  const text = fs.readFileSync(path.join(ROOT, f), 'utf8');
  for (const [name, re] of nativeRules) if (re.test(text)) findings.push(`${f}: ${name}: ${text.match(re)[0]}`);
  for (const m of text.matchAll(/(?:https?|wss?):\/\/[^\s"'`)<>]+/g)) findings.push(`${f}: unexpected URL ${m[0]}`);
}
const exe = path.join(ROOT, 'native', 'bin', 'voxlab-audio.exe');
if (fs.existsSync(exe)) {
  // Read the PE import table names straight from the file: any DLL name ending in .dll is listed in plain ASCII.
  const dlls = [...new Set((fs.readFileSync(exe).toString('latin1').match(/[A-Za-z0-9_\-]+\.dll/gi) || []).map((d) => d.toLowerCase()))];
  const bad = dlls.filter((d) => /^(ws2_32|wsock32|winhttp|wininet|urlmon|iphlpapi|dnsapi|mswsock|winsock)\.dll$/.test(d));
  console.log(`voxlab-audio.exe imports: ${dlls.join(', ')}`);
  if (bad.length) findings.push(`native/bin/voxlab-audio.exe: imports networking DLL ${bad.join(', ')}`);
}
console.log(`Scanned ${files.length + nativeFiles.length} files. URLs found: ${[...urls].join(', ') || 'none'}`);
if (findings.length) { console.error('SCAN FAIL\n' + findings.join('\n')); process.exit(1); }
console.log('SCAN OK: no network APIs, telemetry, updater, crash reporter, remote content or secrets');
