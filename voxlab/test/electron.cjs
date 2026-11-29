// Launches the real desktop app (main.js + preload.js) and checks it boots, gets the mic and registers global hotkeys.
// Run under a display: xvfb-run -a node test/electron.cjs
const { _electron: electron } = require('playwright');
const path = require('path');
(async () => {
  const app = await electron.launch({
    executablePath: require('electron'),
    args: [path.join(__dirname, '..'), '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', '--no-sandbox'],
  });
  const win = await app.firstWindow();
  const errors = [];
  win.on('pageerror', (e) => errors.push(e.message));
  win.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  await win.waitForSelector('.modal', { timeout: 20000 });
  const desktop = await win.evaluate(() => !!window.voxlab?.isDesktop);
  if (!desktop) throw new Error('preload bridge missing');
  await win.click('text=Skip tour');
  await win.click('.topbar >> text=Start mic');
  await win.waitForSelector('.topbar >> text=Mic live', { timeout: 10000 });
  const reg = await win.evaluate(() => window.voxlab.setHotkeys(['Ctrl+Shift+S', 'F8']));
  if (!reg.ok.length) throw new Error('no global hotkeys registered: ' + JSON.stringify(reg));
  await win.click('.nav-item[data-view="board"]');
  await win.click('.pad:has-text("Air horn")');
  await win.waitForSelector('.pad.playing', { timeout: 5000 });
  await win.click('[aria-label="Quick access mode (small window on top)"]');
  await win.waitForTimeout(500);
  const top = await app.evaluate(({ BrowserWindow }) => { const w = BrowserWindow.getAllWindows()[0]; return { onTop: w.isAlwaysOnTop(), size: w.getSize() }; });
  if (!top.onTop) throw new Error('quick access window not on top');
  await app.close();
  const real = errors.filter((e) => !/setSinkId/.test(e));
  if (real.length) throw new Error(real.join('\n'));
  console.log('ELECTRON OK', JSON.stringify({ hotkeys: reg, compact: top }));
})().catch((e) => { console.error('FAIL:', e.message); process.exit(1); });
