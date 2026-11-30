// Native engine UI test. Runs the page in Chromium with a stand-in for the desktop bridge that behaves like
// voxlab-audio.exe (same events, same fields), so the Settings controls, latency rows, settings sync, measure
// button and lost-engine banner can be checked on any OS. The helper itself is tested in native.test.cjs
// (protocol + DSP) and on Windows in native-live.cjs.
// Run: node test/native-ui.cjs
const http = require('http'), fs = require('fs'), path = require('path');
const { chromium } = require('playwright');
const ROOT = path.join(__dirname, '..', 'app');
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.png': 'image/png' };
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const file = path.join(ROOT, decodeURIComponent(p === '/' ? '/index.html' : p));
  if (!file.startsWith(ROOT) || !fs.existsSync(file)) { res.writeHead(404); return res.end(); }
  res.writeHead(200, { 'content-type': TYPES[path.extname(file)] || 'application/octet-stream' });
  fs.createReadStream(file).pipe(res);
});

// Stand-in for window.voxlab: answers native commands the way the helper does.
const MOCK = () => {
  const listeners = [];
  const emit = (e) => setTimeout(() => listeners.forEach((fn) => fn(e)), 5);
  const log = (window.__nativeLog = []);
  const dev = (id, name, def) => ({ id, name, default: def, rate: 48000, channels: 2, sharedMinFrames: 128, sharedDefaultFrames: 480, exclusiveMinFrames: 96 });
  let levelTimer = null;
  window.voxlab = {
    isDesktop: true,
    setHotkeys: async (list) => ({ ok: list.map((b) => b.acc), failed: [] }),
    onHotkey() {}, setCompact: async () => {}, onNetBlocked() {}, netLog: async () => [],
    info: async () => ({ version: 'test', versions: { electron: '45', chrome: '142' }, blockedCount: 0, dataDir: 'C:\\VoxLab', portable: false }),
    openDataFolder: async () => {}, setPortable: async () => {}, clearCache: async () => {}, wipeAndQuit: async () => {}, openLink: async () => {},
    native: {
      available: async () => true,
      onEvent: (fn) => listeners.push(fn),
      cmd: async (cmd, args = []) => {
        log.push([cmd, args]);
        if (cmd === 'devices') emit({ event: 'devices', inputs: [dev('{in-1}', 'Headset Mic', true), dev('{in-2}', 'USB Mic', false)], outputs: [dev('{out-1}', 'CABLE Input', true), dev('{out-2}', 'Speakers', false)] });
        if (cmd === 'start') {
          if (args[0] === '{in-2}') return emit({ event: 'error', message: 'The microphone is in use by another app in exclusive mode.' });
          const side = (name, mode) => ({ name, mode, rate: 48000, channels: 2, bits: 32, float: true, periodFrames: 128, periodMs: 2.667, bufferFrames: 256, streamLatencyMs: 0 });
          emit({ event: 'started', rate: 48000, input: side('Headset Mic', args[2]), output: side('CABLE Input', args[2]), pitchXfadeMs: 2.5 });
          levelTimer = setInterval(() => listeners.forEach((fn) => fn({ event: 'levels', in: -20, out: -18, clipIn: false, clipOut: false, gate: true })), 33);
          setTimeout(() => emit({ event: 'stats', underruns: 0, drops: 0, inputGlitches: 0, outputStarved: 0, loadAvg: 1.2, loadMax: 3.4, bufferMs: 1.5, outputQueueMs: 5.333, pitchMs: 3.9, voicePathMs: 5.2 }), 50);
        }
        if (cmd === 'stop') { clearInterval(levelTimer); emit({ event: 'stopped' }); }
        if (cmd === 'measure') emit({ event: 'measured', ok: true, ms: 8.4, min: 8.1, max: 8.9, runs: args[0] || 5, deviceMs: 1.2 });
        return true;
      },
    },
    __emit: emit,
  };
};

(async () => {
  await new Promise((r) => server.listen(0, r));
  const url = 'http://localhost:' + server.address().port + '/';
  const browser = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', '--autoplay-policy=no-user-gesture-required'] });
  const ctx = await browser.newContext({ viewport: { width: 1400, height: 900 }, permissions: ['microphone'] });
  await ctx.addInitScript(MOCK);
  await ctx.addInitScript(() => { if (!localStorage.getItem('voxlab.state.v1')) localStorage.setItem('voxlab.state.v1', JSON.stringify({ version: 1, onboarded: true })); });
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push('pageerror: ' + e.message));
  page.on('console', (m) => { if (m.type() === 'error') errors.push('console: ' + m.text()); });
  const results = [];
  const check = (name, ok, detail = '') => { results.push({ name, ok: !!ok, detail }); console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? '  (' + detail + ')' : ''}`); };
  const log = () => page.evaluate(() => window.__nativeLog);
  const state = async () => { await page.waitForTimeout(400); return page.evaluate(() => JSON.parse(localStorage.getItem('voxlab.state.v1'))); };

  await page.goto(url);
  await page.waitForSelector('.nav-item[data-view="settings"]');
  await page.click('.nav-item[data-view="settings"]');
  await page.waitForSelector('text=Native low latency (WASAPI)');
  check('engine choice shown when the helper is available', true);

  await page.click('text=Native low latency (WASAPI)');
  await page.waitForSelector('text=Microphone (native)');
  check('switching to native lists native devices', (await log()).some(([c]) => c === 'devices'));
  check('native device names appear', await page.locator('option', { hasText: 'Headset Mic (default)' }).count() > 0 && await page.locator('option', { hasText: 'CABLE Input (default)' }).count() > 0);
  check('device periods shown', await page.locator('text=smallest shared period 128 frames (2.67 ms)').count() > 0);
  check('engine saved', (await state()).settings.engine === 'native');

  // Start the mic: must go to the native helper, not getUserMedia.
  await page.evaluate(() => import('./app.js').then((m) => m.act.startMic()));
  await page.waitForTimeout(300);
  const l1 = await log();
  const start = l1.find(([c]) => c === 'start');
  check('Start mic starts the native engine', start && start[1][0] === 'default' && start[1][2] === 'lowlat', JSON.stringify(start));
  const setIdx = l1.findIndex(([c]) => c === 'set'), startIdx = l1.findIndex(([c]) => c === 'start');
  check('settings are sent before the stream starts', setIdx >= 0 && setIdx < startIdx);
  const first = l1[setIdx][1][0];
  check('full voice + options sent first', ['pitch', 'eq', 'order', 'changerOn', 'master', 'limiter', 'pitchWindow'].every((k) => k in first), Object.keys(first).length + ' keys');
  check('no web microphone stream while native runs', await page.evaluate(() => import('./app.js').then((m) => !m.E.stream && m.E.nativeRunning)));

  // Voice change syncs only the changed keys.
  await page.evaluate(() => window.__nativeLog.length = 0);
  await page.evaluate(() => import('./app.js').then((m) => m.act.applyPreset('robot')));
  await page.waitForTimeout(200);
  const sets = (await log()).filter(([c]) => c === 'set');
  check('preset change is sent to the native engine', sets.length >= 1);
  check('only changed values are sent', sets.length && !('master' in sets[sets.length - 1][1][0]), JSON.stringify(sets.map((s) => Object.keys(s[1][0]))));

  // Mute goes through the same path.
  await page.evaluate(() => window.__nativeLog.length = 0);
  await page.evaluate(() => import('./app.js').then((m) => m.act.setAudio({ muted: true })));
  await page.waitForTimeout(100);
  check('mute reaches the native engine', (await log()).some(([c, a]) => c === 'set' && a[0].muted === '1'));
  await page.evaluate(() => import('./app.js').then((m) => m.act.setAudio({ muted: false })));

  // Latency monitor rows.
  await page.waitForTimeout(1200);
  const lat = await page.locator('#sec-latency').innerText();
  check('latency monitor shows native values', /Native \(WASAPI\)/.test(lat) && /128 frames \(2\.67 ms\), lowlat/.test(lat) && /1\.5 ms/.test(lat) && /Output queue\s*5\.3 ms/.test(lat), lat.replace(/\s+/g, ' ').slice(120, 420));
  check('meters follow native levels', await page.evaluate(() => import('./app.js').then((m) => m.E.levels().in.peak > -25)));

  await page.click('text=Measure round trip');
  await page.waitForSelector('text=Measured round trip: 8.4 ms (median of 5).');
  check('measure uses the native engine', (await log()).some(([c]) => c === 'measure'));
  await page.waitForTimeout(1100);
  const lat2 = (await page.locator('#sec-latency').innerText()).replace(/\s+/g, ' ');
  check('round trip, device path and voice delay shown', /Path between devices 1\.2 ms/.test(lat2) && /Your voice delay about 9\.9 ms/.test(lat2) && /Inside VoxLab \(estimate\) 9\.5 ms/.test(lat2), lat2.match(/Measured round trip.{0,160}/)?.[0]);

  // Measured voice path readout (pitch voice: buffers + shifter).
  await page.evaluate(() => import('./app.js').then((m) => m.act.applyPreset('deep')));
  await page.waitForTimeout(1200);
  const head = await page.locator('text=Your voice in VoxLab').first().innerText().catch(() => '');
  check('measured voice delay shown with the pitch shifter', /9\.1 ms/.test(head) && /buffers 5\.2 ms \+ pitch shifter 3\.9 ms/.test(head) && /under 10 ms/.test(head), head);
  const lat3 = (await page.locator('#sec-latency').innerText()).replace(/\s+/g, ' ');
  check('latency monitor shows the measured voice path', /Voice path \(measured\) 5\.2 ms \+ pitch shifter 3\.9 ms = 9\.1 ms/.test(lat3), lat3.match(/Voice path.{0,80}/)?.[0]);

  // One-click lowest latency: exclusive mode, smallest period.
  await page.evaluate(() => window.__nativeLog.length = 0);
  await page.click('text=Set up lowest latency');
  await page.waitForTimeout(500);
  check('Set up lowest latency restarts in exclusive mode with the smallest period', (await log()).some(([c, a]) => c === 'start' && a[2] === 'exclusive' && a[3] === 0));

  // Mode change restarts with the new mode.
  await page.evaluate(() => window.__nativeLog.length = 0);
  await page.click('text=Low-latency shared (recommended)');
  await page.waitForTimeout(400);
  await page.evaluate(() => window.__nativeLog.length = 0);
  await page.click('text=Exclusive (lowest)');
  await page.waitForTimeout(400);
  const l2 = await log();
  check('mode change restarts the stream', l2.some(([c]) => c === 'stop') && l2.some(([c, a]) => c === 'start' && a[2] === 'exclusive'));
  await page.click('[aria-label="Native period"] >> text=256');
  await page.waitForTimeout(400);
  check('period is passed to the engine', (await log()).some(([c, a]) => c === 'start' && a[3] === 256));

  // Recording the voice is blocked with a clear message in native mode.
  // A failed start shows a banner with a way back.
  await page.selectOption('select:near(:text("Microphone (native)"))', '{in-2}').catch(() => {});
  await page.waitForTimeout(400);
  const banner = await page.locator('text=The native engine could not start').count();
  check('start error shows a banner', banner > 0);
  check('banner offers the standard engine', await page.locator('text=Use the standard engine').count() > 0);
  await page.selectOption('select:near(:text("Microphone (native)"))', 'default').catch(() => {});
  await page.waitForTimeout(400);

  // Lost engine (device unplugged / helper crashed).
  await page.evaluate(() => window.voxlab.__emit({ event: 'lost', message: 'The output device was removed.' }));
  await page.waitForTimeout(200);
  check('lost engine shows a restart banner', await page.locator('.banner >> text=Restart').count() > 0 || await page.locator('text=Restart').count() > 0);

  // Back to the standard engine.
  await page.click('text=Standard (Web Audio)');
  await page.waitForTimeout(300);
  check('switching back saves the standard engine', (await state()).settings.engine === 'web');
  check('native controls hidden on standard engine', await page.locator('text=Microphone (native)').count() === 0);

  check('no page errors', errors.length === 0, errors.join(' / '));
  await browser.close(); server.close();
  const passed = results.filter((r) => r.ok).length;
  fs.writeFileSync(path.join(__dirname, 'native-ui-result.json'), JSON.stringify({ passed, total: results.length, results }, null, 2));
  console.log(`${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
})().catch((e) => { console.error(e); process.exit(1); });
