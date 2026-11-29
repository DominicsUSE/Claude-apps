// Network verification: runs the real desktop app under strace (every connect() from every
// process the app starts is logged by the Linux kernel interface), exercises every feature,
// then fails if any connection went anywhere except this machine (loopback is Playwright's
// own control channel). Also checks the in-app blocker and the Content-Security-Policy.
// Run: xvfb-run -a node test/network.cjs
const { _electron: electron } = require('playwright');
const fs = require('fs'), os = require('os'), path = require('path');

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'voxlab-net-'));
const log = path.join(dir, 'connect.log');
const wrapper = path.join(dir, 'electron-strace.sh');
fs.writeFileSync(wrapper, `#!/bin/sh\nexec strace -f -qq -e trace=connect,sendto,sendmsg -o "${log}" "${require('electron')}" "$@"\n`, { mode: 0o755 });

const wav = (() => { const n = 8000, b = Buffer.alloc(44 + n * 2); b.write('RIFF', 0); b.writeUInt32LE(36 + n * 2, 4); b.write('WAVEfmt ', 8); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22); b.writeUInt32LE(16000, 24); b.writeUInt32LE(32000, 28); b.writeUInt16LE(2, 32); b.writeUInt16LE(16, 34); b.write('data', 36); b.writeUInt32LE(n * 2, 40); for (let i = 0; i < n; i++) b.writeInt16LE(Math.round(Math.sin(i / 8) * 8000), 44 + i * 2); return b; })();

(async () => {
  const env = { ...process.env };
  for (const k of Object.keys(env)) if (/proxy/i.test(k)) delete env[k]; // no proxy hints: anything that connects shows its real target
  const app = await electron.launch({
    executablePath: wrapper, env,
    args: [path.join(__dirname, '..'), '--use-fake-device-for-media-stream', '--no-sandbox', '--user-data-dir=' + path.join(dir, 'data')],
  });
  const win = await app.firstWindow();
  const errors = [];
  win.on('pageerror', (e) => errors.push(e.message));
  await win.waitForSelector('.modal', { timeout: 30000 });
  await win.click('text=Skip tour');
  await win.click('.topbar >> text=Start mic');
  await win.waitForSelector('.topbar >> text=Mic live', { timeout: 15000 });
  const btn = (scope, name) => win.locator(scope).getByRole('button', { name, exact: true });

  for (const v of ['home', 'changer', 'board', 'effects', 'library', 'recorder', 'studio', 'presets', 'favorites', 'privacy', 'settings']) {
    await win.click(`.nav-item[data-view="${v}"]`);
    await win.waitForTimeout(300);
  }
  await win.click('.nav-item[data-view="effects"]');
  await win.click('.card:has-text("Robot") >> text=Use');
  await win.click('.nav-item[data-view="board"]');
  await win.click('.pad:has-text("Air horn")');
  await win.click('.pad:has-text("Rimshot")');
  const [chooser] = await Promise.all([win.waitForEvent('filechooser'), win.click('text=Import sounds')]);
  await chooser.setFiles({ name: 'beep.wav', mimeType: 'audio/wav', buffer: wav });
  await win.waitForSelector('.pad:has-text("beep")');
  await win.click('.pad:has-text("beep")');
  await win.click('.nav-item[data-view="library"]');
  await win.click('[aria-label="Add Coin to Main"]');
  await win.click('.nav-item[data-view="recorder"]');
  await btn('.view', 'Record').click();
  await win.waitForTimeout(1200);
  await win.click('text=Stop & save');
  await win.waitForSelector('.list .item .title:has-text("Recording")', { timeout: 15000 });
  await win.click('.nav-item[data-view="studio"]');
  await win.locator('label.ctl:has-text("Pitch") input[type=range]').first().fill('5');
  await win.click('text=Save as new preset');
  await win.locator('dialog[open] input[type=text]').fill('Net test voice');
  await btn('dialog[open]', 'Save').click();
  await win.click('.nav-item[data-view="privacy"]');
  await btn('.view', 'Set up vault').click();
  await win.locator('dialog[open] input[type=password]').nth(0).fill('network test pw');
  await win.locator('dialog[open] input[type=password]').nth(1).fill('network test pw');
  await btn('dialog[open]', 'Create vault').click();
  await win.waitForSelector('.toast:has-text("Vault created")', { timeout: 20000 });
  await win.click('.nav-item[data-view="settings"]');
  await win.click('text=Run audio check');
  await win.waitForTimeout(4500);
  await win.click('[aria-label="Quick access mode (small window on top)"]');
  await win.waitForTimeout(400);
  await win.click('[aria-label="Exit quick access mode"]');

  // the page cannot reach the internet (CSP), and the main-process blocker cancels anything that tries
  const cspResult = await win.evaluate(() => fetch('https://example.com/').then(() => 'reached', () => 'blocked'));
  const blockerResult = await app.evaluate(async ({ session }) => { try { await session.defaultSession.fetch('https://example.com/'); return 'reached'; } catch (e) { return String(e.message || e); } });
  const blockedCount = (await win.evaluate(() => window.voxlab.netLog())).count;
  const sec = await win.evaluate(async () => { const r = await fetch('voxlab://app/index.html'); return r.headers.get('content-security-policy'); });
  const camera = await win.evaluate(() => navigator.mediaDevices.getUserMedia({ video: true }).then(() => 'granted', (e) => e.name));
  await app.close();

  const lines = fs.readFileSync(log, 'utf8').split('\n');
  const outbound = [];
  for (const l of lines) {
    const v4 = l.match(/sa_family=AF_INET, sin_port=htons\((\d+)\), sin_addr=inet_addr\("([\d.]+)"\)/);
    const v6 = l.match(/sa_family=AF_INET6, sin6_port=htons\((\d+)\).*inet_pton\(AF_INET6, "([^"]+)"/);
    const hit = v4 || v6;
    if (!hit) continue;
    const addr = hit[2];
    if (addr.startsWith('127.') || addr === '::1' || addr.startsWith('::ffff:127.')) continue;
    outbound.push(addr + ':' + hit[1]);
  }
  const inetCalls = lines.filter((l) => /AF_INET/.test(l)).length;
  const report = { straceLines: lines.length, inetSocketCalls: inetCalls, outbound, cspResult, blockerResult, blockedCount, cspHeader: !!sec, camera, errors };
  console.log(JSON.stringify(report, null, 2));
  fs.writeFileSync(path.join(__dirname, 'network-result.json'), JSON.stringify({ ...report, ranAt: new Date().toISOString() }, null, 2));
  const ok = outbound.length === 0 && cspResult === 'blocked' && /ERR_BLOCKED_BY_CLIENT/.test(blockerResult) && blockedCount >= 1 && sec && camera !== 'granted' && !errors.length;
  if (!ok) { console.error('NETWORK FAIL'); process.exit(1); }
  console.log('NETWORK OK: no outbound connections');
})().catch((e) => { console.error('FAIL:', e.message); process.exit(1); });
