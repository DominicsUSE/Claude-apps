// Boots the real desktop app (main.js + preload.js): mic via the permission handler, global hotkeys,
// quick access window, IPC input validation, and "Remove all VoxLab data".
// Run under a display: xvfb-run -a node test/electron.cjs
const { _electron: electron } = require('playwright');
const fs = require('fs'), os = require('os'), path = require('path');
const launch = (dataDir) => electron.launch({
  executablePath: require('electron'),
  args: [path.join(__dirname, '..'), '--use-fake-device-for-media-stream', '--no-sandbox', '--user-data-dir=' + dataDir],
});
(async () => {
  const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'voxlab-e2e-'));
  const app = await launch(dataDir);
  const win = await app.firstWindow();
  const errors = [];
  win.on('pageerror', (e) => errors.push(e.message));
  await win.waitForSelector('.modal', { timeout: 20000 });
  if (!(await win.evaluate(() => !!window.voxlab?.isDesktop))) throw new Error('preload bridge missing');
  if (await win.evaluate(() => typeof require !== 'undefined' || typeof process !== 'undefined')) throw new Error('Node.js is reachable from the page');
  await win.click('text=Skip tour');
  await win.click('.topbar >> text=Start mic');
  await win.waitForSelector('.topbar >> text=Mic live', { timeout: 10000 });
  const reg = await win.evaluate(() => window.voxlab.setHotkeys(['Ctrl+Shift+S', 'F8', 'bad key; rm -rf', 'x'.repeat(80)]));
  if (reg.ok.length !== 2 || reg.failed.length) throw new Error('hotkey validation: ' + JSON.stringify(reg));
  await win.click('.nav-item[data-view="board"]');
  await win.click('.pad:has-text("Air horn")');
  await win.waitForSelector('.pad.playing', { timeout: 5000 });
  await win.click('[aria-label="Quick access mode (small window on top)"]');
  await win.waitForTimeout(500);
  const top = await app.evaluate(({ BrowserWindow }) => { const w = BrowserWindow.getAllWindows()[0]; return { onTop: w.isAlwaysOnTop(), size: w.getSize() }; });
  if (!top.onTop) throw new Error('quick access window not on top');
  await win.click('[aria-label="Exit quick access mode"]');
  // Native engine bridge: on Windows with the helper built, the page reaches voxlab-audio.exe through main.js;
  // invalid arguments are refused before they reach the helper.
  const nativeAvail = await win.evaluate(() => window.voxlab.native.available());
  const helperBuilt = fs.existsSync(path.join(__dirname, '..', 'native', 'bin', 'voxlab-audio.exe'));
  if (nativeAvail !== (process.platform === 'win32' && helperBuilt)) throw new Error('native.available() wrong: ' + nativeAvail);
  const refused = await win.evaluate(() => Promise.all([
    window.voxlab.native.cmd('start', ['x y', 'default', 'lowlat', 0]).then(() => 'sent', (e) => 'refused'),
    window.voxlab.native.cmd('start', ['default', 'default', 'turbo', 0]).then(() => 'sent', (e) => 'refused'),
    window.voxlab.native.cmd('set', [{ pitch: '1; rm' }]).then(() => 'sent', (e) => 'refused'),
    window.voxlab.native.cmd('format-disk', []).then(() => 'sent', (e) => 'refused'),
  ]));
  if (refused.some((r) => r !== 'refused')) throw new Error('native IPC accepted bad input: ' + refused.join(','));
  let nativeDevices = null;
  if (nativeAvail) {
    nativeDevices = await win.evaluate(() => new Promise((resolve) => {
      window.voxlab.native.onEvent((e) => { if (e.event === 'devices') resolve({ inputs: e.inputs.length, outputs: e.outputs.length }); });
      window.voxlab.native.cmd('devices');
      setTimeout(() => resolve('timeout'), 8000);
    }));
    if (nativeDevices === 'timeout') throw new Error('native helper did not answer through the app');
  }
  const info = await win.evaluate(() => window.voxlab.info());
  if (path.resolve(info.dataDir) !== path.resolve(dataDir)) throw new Error('data dir mismatch: ' + info.dataDir);
  if (fs.readdirSync(dataDir).length === 0) throw new Error('nothing stored in the data folder');
  // Remove all VoxLab data: the app quits and its data folder is deleted
  const closed = new Promise((r) => app.on('close', r));
  await win.evaluate(() => window.voxlab.wipeAndQuit()).catch(() => {});
  await closed;
  // on Windows the folder is removed by a helper once every Chromium process has let go (up to ~15 s)
  for (let i = 0; i < 40 && fs.existsSync(dataDir); i++) await new Promise((r) => setTimeout(r, 500));
  if (fs.existsSync(dataDir)) {
    let diag = '';
    if (process.platform === 'win32') {
      const { execSync } = require('child_process');
      const q = (c) => { try { return execSync(`powershell -NoProfile -Command "${c}"`, { encoding: 'utf8' }).trim(); } catch (e) { return 'ERR ' + (e.stderr || e.message); } };
      diag = '\nhelper processes: ' + (q("Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*EncodedCommand*' -and $_.CommandLine -notlike '*Get-CimInstance*' } | Select-Object -ExpandProperty ProcessId") || 'none') +
        '\nVoxLab/electron processes: ' + (q("Get-Process electron -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id") || 'none') +
        '\ndirect delete: ' + (q(`Remove-Item -LiteralPath '${dataDir}' -Recurse -Force -ErrorAction Stop; 'ok'`));
    }
    throw new Error('data folder still exists 20 s after wipe: ' + (fs.existsSync(dataDir) ? fs.readdirSync(dataDir).join(', ') : '(gone after direct delete)') + diag);
  }
  if (errors.length) throw new Error(errors.join('\n'));
  console.log('ELECTRON OK', JSON.stringify({ hotkeys: reg, compact: top, native: nativeAvail ? nativeDevices : 'not available here', wiped: true }));
})().catch((e) => { console.error('FAIL:', e.message); process.exit(1); });
