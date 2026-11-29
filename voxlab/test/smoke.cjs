// End-to-end smoke test: serves app/ and drives it in Chromium with a fake microphone.
// Run: node test/smoke.cjs [screenshotDir]
const http = require('http'), fs = require('fs'), path = require('path');
const { chromium } = require('playwright');
const ROOT = path.join(__dirname, '..', 'app');
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.png': 'image/png' };
const shots = process.argv[2];

const server = http.createServer((req, res) => {
  const file = path.join(ROOT, decodeURIComponent(new URL(req.url, 'http://x').pathname === '/' ? '/index.html' : new URL(req.url, 'http://x').pathname));
  if (!file.startsWith(ROOT) || !fs.existsSync(file)) { res.writeHead(404); return res.end(); }
  res.writeHead(200, { 'content-type': TYPES[path.extname(file)] || 'application/octet-stream' });
  fs.createReadStream(file).pipe(res);
});

(async () => {
  await new Promise((r) => server.listen(0, r));
  const url = 'http://localhost:' + server.address().port + '/';
  const browser = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', '--autoplay-policy=no-user-gesture-required'] });
  const ctx = await browser.newContext({ viewport: { width: 1400, height: 900 }, permissions: ['microphone'] });
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push('pageerror: ' + e.message));
  page.on('console', (m) => { if (m.type() === 'error') errors.push('console: ' + m.text()); });
  const fail = (msg) => { throw new Error(msg + (errors.length ? '\n' + errors.join('\n') : '')); };
  const shot = async (name) => { if (shots) await page.screenshot({ path: path.join(shots, name + '.png') }); };

  await page.goto(url);
  await page.waitForSelector('.modal');
  await shot('00-onboarding');
  await page.click('text=Set up my mic');
  await page.click('text=Allow microphone');
  await page.waitForSelector('text=Talk and watch');
  await page.click('.modal >> text=Next');
  await page.click('.modal >> text=Next');
  await page.click('.modal .preset-chip:has-text("Robot")');
  await page.click('text=Start using VoxLab');
  await page.waitForTimeout(400);

  const state = async () => { await page.waitForTimeout(350); return page.evaluate(() => JSON.parse(localStorage.getItem('voxlab.state.v1'))); };
  if ((await state()).activePreset !== 'robot') fail('preset from onboarding not applied');

  // mic is live and the engine produces output
  await page.waitForTimeout(1200);
  const live = await page.locator('.topbar').innerText();
  if (!live.includes('Mic live')) fail('mic not live: ' + live);
  // the fake microphone beeps once a second, so watch the meter for a few seconds
  const outW = await page.evaluate(async () => { let best = 0; for (let i = 0; i < 60; i++) { best = Math.max(best, ...[...document.querySelectorAll('[data-meter="out"]')].map((m) => parseFloat(m.style.width) || 0)); await new Promise((r) => setTimeout(r, 50)); } return best; });
  if (outW <= 0) fail('output meter shows no signal');
  await shot('01-home');

  for (const [view, label] of [['changer', 'Voice Changer'], ['board', 'Soundboard'], ['effects', 'Voice Effects'], ['library', 'Sound Library'], ['recorder', 'Recorder'], ['studio', 'Voice Studio'], ['presets', 'Presets'], ['favorites', 'Favorites'], ['privacy', 'Privacy & Security'], ['settings', 'Settings']]) {
    await page.click(`.nav-item[data-view="${view}"]`);
    await page.waitForSelector(`.view h1:has-text("${label}")`);
    await page.waitForTimeout(250);
    await shot('v-' + view);
  }

  // voice effects: switch presets, studio slider changes engine
  await page.click('.nav-item[data-view="effects"]');
  await page.click('.card:has-text("Monster") >> text=Use');
  if ((await state()).activePreset !== 'monster') fail('monster preset not applied');
  await page.click('.nav-item[data-view="studio"]');
  const pitchSlider = page.locator('label.ctl:has-text("Pitch") input[type=range]').first();
  await pitchSlider.fill('7');
  await page.waitForTimeout(300);
  if ((await page.evaluate(() => JSON.parse(localStorage.getItem('voxlab.state.v1')).voice.pitch)) !== 7) fail('studio pitch not saved');
  // reorder effect chain
  await page.click('[aria-label="Move Equalizer earlier"]');
  if ((await state()).voice.order[0] !== 'eq') fail('chain order not changed');

  // soundboard: play a sound, check it is playing, stop all
  await page.click('.nav-item[data-view="board"]');
  await page.click('.pad:has-text("Air horn")');
  await page.waitForTimeout(400);
  if (!(await page.locator('.pad.playing:has-text("Air horn")').count())) fail('air horn not playing');
  await shot('02-board-playing');
  await page.keyboard.press('Control+Shift+S');
  await page.waitForTimeout(200);
  if (await page.locator('.pad.playing').count()) fail('stop all hotkey did not stop');
  // numpad hotkey plays a sound
  await page.keyboard.press('Numpad2');
  await page.waitForTimeout(300);
  if (!(await page.locator('.pad.playing:has-text("Rimshot")').count())) fail('numpad hotkey did not play rimshot');
  // search across pages
  await page.fill('input[aria-label="Search sounds"]', 'laser');
  await page.waitForTimeout(200);
  if ((await page.locator('.board .pad').count()) !== 1) fail('search did not filter to laser');
  await page.fill('input[aria-label="Search sounds"]', '');
  // edit dialog opens with waveform
  await page.click('.pad:has-text("Boing")', { button: 'right' });
  await page.click('.menu >> text=Edit…');
  await page.waitForSelector('dialog.modal canvas.wave');
  await shot('03-edit-sound');
  await page.fill('dialog.modal input[maxlength="60"]', 'Big Boing');
  await page.locator('dialog.modal').getByRole('button', { name: 'Save', exact: true }).click();
  if (!(await page.locator('.pad:has-text("Big Boing")').count())) fail('rename did not save');

  // import a real WAV file
  const wav = (() => { const n = 8000, b = Buffer.alloc(44 + n * 2); b.write('RIFF', 0); b.writeUInt32LE(36 + n * 2, 4); b.write('WAVEfmt ', 8); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22); b.writeUInt32LE(16000, 24); b.writeUInt32LE(32000, 28); b.writeUInt16LE(2, 32); b.writeUInt16LE(16, 34); b.write('data', 36); b.writeUInt32LE(n * 2, 40); for (let i = 0; i < n; i++) b.writeInt16LE(Math.round(Math.sin(i / 8) * 8000), 44 + i * 2); return b; })();
  const [chooser] = await Promise.all([page.waitForEvent('filechooser'), page.click('text=Import sounds')]);
  await chooser.setFiles({ name: 'my beep.wav', mimeType: 'audio/wav', buffer: wav });
  await page.waitForSelector('.pad:has-text("my beep")');
  await page.click('.pad:has-text("my beep")');
  await page.waitForTimeout(200);
  if (!(await page.locator('.pad.playing:has-text("my beep")').count())) fail('imported sound did not play');

  // library: add a sound to the page
  await page.click('.nav-item[data-view="library"]');
  await page.click('[aria-label="Add Coin to Main"]');
  if (!Object.values((await state()).sounds).some((s) => s.source.key === 'coin' && true)) fail('library add failed');

  // recorder: record 1.5 s of changed voice and get a recording
  await page.click('.nav-item[data-view="recorder"]');
  await page.locator('.view').getByRole('button', { name: 'Record', exact: true }).click();
  await page.waitForTimeout(1500);
  if (!(await page.locator('.topbar .rec-pill').count())) fail('no REC indicator in top bar');
  await page.click('text=Stop & save');
  await page.waitForSelector('.list .item .title:has-text("Recording")');
  await shot('04-recorder');

  // presets: save current voice and a profile
  await page.click('.nav-item[data-view="studio"]');
  await page.click('text=Save as new preset');
  await page.fill('dialog.modal input[type=text]', 'Test voice');
  await page.locator('dialog.modal').getByRole('button', { name: 'Save', exact: true }).click();
  await page.waitForSelector('.toast:has-text("Test voice")', { timeout: 5000 });
  const st2 = await state();
  if (!st2.presets.some((p) => p.name === 'Test voice')) { await shot('err-preset'); fail('preset not saved: ' + JSON.stringify(st2.presets.map((p) => p.name)) + ' dialogs=' + (await page.locator('dialog[open]').count())); }


  // ---------- privacy: vault, protected recording, private preset, encrypted backup ----------
  const btnIn = (scope, name) => page.locator(scope).getByRole('button', { name, exact: true });
  await page.click('.nav-item[data-view="privacy"]');
  await page.waitForSelector('text=Your voice. Your sounds. Your computer.');
  await shot('08-privacy');
  await btnIn('.view', 'Set up vault').click();
  await page.locator('dialog[open] input[type=password]').nth(0).fill('a strong vault pw');
  await page.locator('dialog[open] input[type=password]').nth(1).fill('a strong vault pw');
  await btnIn('dialog[open]', 'Create vault').click();
  await page.waitForSelector('.toast:has-text("Vault created")', { timeout: 15000 });

  await page.click('.nav-item[data-view="recorder"]');
  await page.locator('.list .item button[aria-label^="More for Recording"]').first().click();
  await page.click('.menu >> text=Protect with vault');
  await page.waitForSelector('.toast:has-text("Recording encrypted")', { timeout: 15000 });
  const raw = await page.evaluate(() => new Promise((res) => { const r = indexedDB.open('voxlab'); r.onsuccess = () => { const q = r.result.transaction('recordings').objectStore('recordings').getAll(); q.onsuccess = () => res(q.result.map((x) => ({ protected: !!x.protected, keys: Object.keys(x).sort().join(','), json: JSON.stringify({ ...x, data: undefined, blob: undefined }) }))); }; }));
  const prot = raw.find((x) => x.protected);
  if (!prot || /Recording|name|duration|folder/.test(prot.keys) || prot.json.includes('Recording')) fail('protected recording leaks details: ' + JSON.stringify(prot));

  await page.click('.nav-item[data-view="privacy"]');
  await btnIn('.view', 'Lock now').click();
  await page.click('.nav-item[data-view="recorder"]');
  await page.waitForSelector('.list .item .title:has-text("Protected recording")');
  await btnIn('.view .list', 'Unlock').first().click();
  await page.locator('dialog[open] input[type=password]').fill('wrong password');
  await btnIn('dialog[open]', 'Unlock').click();
  await page.waitForSelector('.toast:has-text("Wrong password")', { timeout: 15000 });
  await btnIn('.view .list', 'Unlock').first().click();
  await page.locator('dialog[open] input[type=password]').fill('a strong vault pw');
  await btnIn('dialog[open]', 'Unlock').click();
  await page.waitForSelector('.toast:has-text("Vault unlocked")', { timeout: 15000 });
  await page.waitForSelector('.list .item .title:has-text("🔒 Recording")');
  await shot('09-recorder-vault');

  // private preset: name must disappear from plain storage
  await page.click('.nav-item[data-view="presets"]');
  await page.locator('button[aria-label="More for Test voice"]').first().click();
  await page.click('.menu >> text=Make private (encrypt)');
  await page.waitForSelector('.toast:has-text("now private")', { timeout: 15000 });
  const ls = await page.evaluate(() => localStorage.getItem('voxlab.state.v1'));
  if (ls.includes('Test voice')) fail('private preset name still stored in plain text');

  // encrypted backup export, then restore it
  await page.click('.nav-item[data-view="privacy"]');
  await btnIn('.view', 'Export all my data').click();
  await page.locator('dialog[open] input[type=password]').nth(0).fill('backup password');
  await page.locator('dialog[open] input[type=password]').nth(1).fill('backup password');
  const [dl] = await Promise.all([page.waitForEvent('download', { timeout: 30000 }), btnIn('dialog[open]', 'Export').click()]);
  const file = await dl.path();
  const content = require('fs').readFileSync(file, 'utf8');
  const box = JSON.parse(content);
  if (box.type !== 'voxlab-encrypted' || box.cipher !== 'AES-256-GCM' || box.kdf.alg !== 'argon2id' || /Air horn|Test voice|Recording/.test(content)) fail('backup not encrypted properly');
  const [chooser2] = await Promise.all([page.waitForEvent('filechooser'), btnIn('.view', 'Restore a backup').click()]);
  await chooser2.setFiles(file);
  await page.locator('dialog[open] input[type=password]').fill('backup password');
  await btnIn('dialog[open]', 'Open').click();
  await btnIn('dialog[open]', 'Restore').click({ timeout: 20000 });
  await page.waitForSelector('.toast:has-text("Backup merged")', { timeout: 20000 });

  // delete selected recording from the privacy center
  await page.click('.nav-item[data-view="privacy"]');
  await page.waitForSelector('.view .list label.item input[type=checkbox]');
  const before = await page.locator('.view .list label.item').count();
  await page.locator('.view .list label.item input[type=checkbox]').first().check();
  await btnIn('.view', 'Delete selected').click();
  await btnIn('dialog[open]', 'Delete').click();
  await page.waitForTimeout(600);
  const after = await page.locator('.view .list label.item').count();
  if (after !== before - 1) fail(`delete selected: ${before} -> ${after}`);

  // quick access mode
  await page.click('[aria-label="Quick access mode (small window on top)"]');
  await page.waitForSelector('body.compact .compact-ui .pad');
  await page.setViewportSize({ width: 380, height: 600 });
  await shot('05-compact');
  await page.click('[aria-label="Exit quick access mode"]');
  await page.setViewportSize({ width: 1400, height: 900 });

  // troubleshooter runs
  await page.click('.nav-item[data-view="settings"]');
  await page.click('text=Run audio check');
  await page.waitForSelector('.check', { timeout: 10000 });
  await page.waitForTimeout(3500);
  await shot('06-troubleshooter');

  // light theme renders
  await page.click('.seg button:has-text("Light")');
  await page.click('.nav-item[data-view="home"]');
  await page.waitForTimeout(300);
  await shot('07-light');

  await browser.close();
  server.close();
  const real = errors.filter((e) => !/setSinkId|favicon/.test(e));
  if (real.length) { console.error(real.join('\n')); process.exit(1); }
  console.log('SMOKE OK');
})().catch(async (e) => { console.error('FAIL:', e.message); process.exit(1); });
