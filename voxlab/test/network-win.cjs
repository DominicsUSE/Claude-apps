// Windows network check. Drives the real desktop app while polling Windows' own TCP connection
// table (Get-NetTCPConnection) for every VoxLab process, and lists DNS lookups made meanwhile.
// Run on Windows: node test/network-win.cjs
const { _electron: electron } = require('playwright');
const { exec } = require('child_process');
const fs = require('fs'), os = require('os'), path = require('path');
const ps = (cmd) => new Promise((resolve) => exec(`powershell -NoProfile -NonInteractive -Command "${cmd}"`, { maxBuffer: 1 << 24 }, (e, out) => resolve(e ? '' : out)));
const local = (a) => /^(127\.|::1$|0\.0\.0\.0$|::$|::ffff:127\.)/.test(a);

(async () => {
  await ps('Clear-DnsClientCache');
  const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'voxlab-netwin-'));
  const app = await electron.launch({ executablePath: require('electron'), args: [path.join(__dirname, '..'), '--use-fake-device-for-media-stream', '--user-data-dir=' + dataDir] });
  const win = await app.firstWindow();
  const pageErrors = [];
  win.on('pageerror', (e) => pageErrors.push(e.message));
  win.on('console', (m) => { if (m.type() === 'error') pageErrors.push(m.text()); });
  globalThis.__diag = async () => {
    const toasts = await win.evaluate(() => document.querySelector('.toasts')?.innerText || '').catch(() => '');
    if (process.env.SHOTS) await win.screenshot({ path: path.join(process.env.SHOTS, 'network-win-failure.png') }).catch(() => {});
    return `\ntoasts: ${toasts}\npage errors: ${pageErrors.join(' | ') || 'none'}`;
  };
  const outbound = new Map();
  let polls = 0, running = true;
  const poll = (async () => {
    while (running) {
      const pids = new Set(await app.evaluate(({ app: a }) => a.getAppMetrics().map((m) => m.pid)).catch(() => []));
      const raw = await ps('Get-NetTCPConnection | Select-Object OwningProcess,RemoteAddress,RemotePort | ConvertTo-Json -Compress');
      let rows = [];
      try { rows = JSON.parse(raw || '[]'); if (!Array.isArray(rows)) rows = [rows]; } catch {}
      for (const r of rows) if (pids.has(r.OwningProcess) && !local(r.RemoteAddress)) outbound.set(`${r.RemoteAddress}:${r.RemotePort}`, r.OwningProcess);
      polls++;
    }
  })();
  const btn = (scope, name) => win.locator(scope).getByRole('button', { name, exact: true });
  await win.waitForSelector('.modal', { timeout: 30000 });
  await win.click('text=Skip tour');
  await win.click('.topbar >> text=Start mic');
  await win.waitForSelector('.topbar >> text=Mic live', { timeout: 15000 });
  for (const v of ['home', 'changer', 'studio', 'board', 'library', 'recorder', 'presets', 'profiles', 'privacy', 'settings']) { await win.click(`.nav-item[data-view="${v}"]`); await win.waitForTimeout(400); }
  await win.click('.nav-item[data-view="changer"]');
  await win.click('.card:has-text("Robot") .card-main');
  await win.click('.nav-item[data-view="board"]');
  await win.click('.pad:has-text("Air horn")');
  await win.click('.nav-item[data-view="recorder"]');
  await btn('.view', 'Record').click();
  await win.waitForTimeout(1500);
  await win.click('text=Stop & save');
  await win.waitForSelector('.list .item .title:has-text("Recording")', { timeout: 15000 });
  await win.click('.nav-item[data-view="privacy"]');
  await btn('.view', 'Set up vault').click();
  await win.locator('dialog[open] input[type=password]').nth(0).fill('windows test pw');
  await win.locator('dialog[open] input[type=password]').nth(1).fill('windows test pw');
  await btn('dialog[open]', 'Create vault').click();
  // Chromium's fake microphone is a loud beep, so a real "clipping" warning can appear here once the machine has
  // an audio device; only a vault message counts.
  await win.waitForSelector('.toast:has-text("Vault created"), .toast.error:not(:has-text("clipping"))', { timeout: 30000 });
  const vaultToast = await win.evaluate(() => [...document.querySelectorAll('.toast')].map((t) => t.innerText).filter((t) => !/clipping/.test(t)).join(' / '));
  if (!/Vault created/.test(vaultToast)) throw new Error('vault creation failed: ' + vaultToast);
  await win.waitForTimeout(3000);
  const blocked = (await win.evaluate(() => window.voxlab.netLog())).count;
  running = false;
  await poll;
  await app.close();
  const dns = (await ps('Get-DnsClientCache | Select-Object -ExpandProperty Entry')).split(/\r?\n/).map((x) => x.trim()).filter(Boolean);
  const report = { polls, outbound: [...outbound.keys()], blockedByApp: blocked, dnsCacheEntriesDuringRun: [...new Set(dns)] };
  console.log(JSON.stringify(report, null, 2));
  fs.writeFileSync(path.join(__dirname, 'network-win-result.json'), JSON.stringify({ ...report, ranAt: new Date().toISOString(), os: os.release() }, null, 2));
  const googleish = report.dnsCacheEntriesDuringRun.filter((d) => /gvt1|googleapis|gstatic|google\.com|clients\d?\.google/i.test(d));
  if (report.outbound.length || googleish.length || polls < 3) { console.error('WINDOWS NETWORK FAIL', googleish); process.exit(1); }
  console.log(`WINDOWS NETWORK OK: ${polls} connection-table checks, no outbound TCP from VoxLab`);
})().catch(async (e) => { console.error('FAIL:', e.message, globalThis.__diag ? await globalThis.__diag() : ''); process.exit(1); });
