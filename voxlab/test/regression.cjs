// Unit and regression tests that run inside the real app (Chromium, fake microphone).
// Each "bug:" test reproduces a bug found in the 3.0 audit and fails on the 2.0.0 code.
// Run: node test/regression.cjs
const { chromium } = require('playwright');
const serve = require('./serve.cjs');

(async () => {
  const { server, url } = await serve();
  const browser = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', '--autoplay-policy=no-user-gesture-required'] });
  const results = [];
  const errors = [];
  const check = (name, ok, detail = '') => { results.push({ name, ok: !!ok, detail }); };

  // ---------- migration from a 2.0.0 profile ----------
  {
    const ctx = await browser.newContext({ permissions: ['microphone'] });
    const page = await ctx.newPage();
    page.on('pageerror', (e) => errors.push(e.message));
    await page.goto(url + 'vendor/argon2.LICENSE.txt');
    await page.evaluate(() => localStorage.setItem('voxlab.state.v1', JSON.stringify({ version: 1, onboarded: true, view: 'effects', settings: { latency: 'balanced', accent: '#8b5cf6', widgets: [] }, presets: [{ id: 'p1', name: 'Kept preset', voice: { pitch: 3 } }], sounds: {}, pages: [{ id: 'main', name: 'Main', sounds: [] }], activePage: 'main' })));
    await page.goto(url);
    await page.waitForSelector('.view h1');
    const st = await page.evaluate(() => JSON.parse(JSON.stringify((window.__S = null) || null)));
    const m = await page.evaluate(async () => { const a = await import('./app.js'); return { view: a.S.view, buffer: a.S.settings.buffer, accent: a.S.settings.accent, preset: a.S.presets[0]?.name, h1: document.querySelector('.view h1').textContent }; });
    check('migration: 2.0 "Voice Effects" page opens Voice Changer', m.view === 'changer' && m.h1 === 'Voice Changer', JSON.stringify(m));
    check('migration: "balanced" buffer becomes 256 frames', m.buffer === 256, String(m.buffer));
    check('migration: user presets kept', m.preset === 'Kept preset');
    check('migration: old default accent updated', m.accent === '#7c6cf2');
    void st;
    await ctx.close();
  }

  // ---------- bug: CLIP lights were red for the first 1.2 s after launch, with silence ----------
  {
    const c2 = await browser.newContext({ permissions: ['microphone'] });
    const p2 = await c2.newPage();
    await p2.goto(url + 'vendor/argon2.LICENSE.txt');
    await p2.evaluate(() => localStorage.setItem('voxlab.state.v1', JSON.stringify({ version: 1, onboarded: true })));
    await p2.goto(url);
    await p2.waitForSelector('[data-led="any"]');
    const lit = await p2.evaluate(async () => { let n = 0; for (let i = 0; i < 20; i++) { if (document.querySelector('[data-led="any"]').classList.contains('on')) n++; await new Promise((r) => setTimeout(r, 50)); } return n; });
    check('bug: CLIP lights stay off at launch with no sound', lit === 0, `lit in ${lit}/20 samples`);
    await c2.close();
  }

  const ctx = await browser.newContext({ permissions: ['microphone'], viewport: { width: 1400, height: 900 } });
  const page = await ctx.newPage();
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  await page.goto(url);
  await page.waitForSelector('.modal');
  await page.click('text=Skip tour');
  await page.click('.topbar >> text=Start mic');
  await page.waitForSelector('.topbar >> text=Mic live');
  const ev = (fn, arg) => page.evaluate(fn, arg);

  // ---------- unit: hotkeys ----------
  const hk = await ev(async () => {
    const a = await import('./app.js');
    const k = (code, mods = {}) => a.keyFromEvent({ code, ctrlKey: !!mods.c, altKey: !!mods.a, shiftKey: !!mods.s, metaKey: false });
    return { num: k('Numpad3'), ctrl: k('KeyM', { c: 1, s: 1 }), f: k('F8'), bad: k('Comma'), show: a.showKey('num3'), g1: a.globalSafe('F8'), g2: a.globalSafe('K'), g3: a.globalSafe('Ctrl+K'), conflict: !!a.findConflict('num1'), none: a.findConflict('Ctrl+Alt+F12') };
  });
  check('unit: key mapping', hk.num === 'num3' && hk.ctrl === 'Ctrl+Shift+M' && hk.f === 'F8' && hk.bad === null, JSON.stringify(hk));
  check('unit: key display and global-safety rules', hk.show === 'Num 3' && hk.g1 && !hk.g2 && hk.g3);
  check('unit: hotkey conflict detection', hk.conflict && hk.none === undefined);

  // ---------- unit: WAV encoder round trip, effect bypass rules, volume math ----------
  const u = await ev(async () => {
    const { encodeWav, moduleActive, cloneVoice, DEFAULT_VOICE } = await import('./engine.js');
    const { E } = await import('./app.js');
    const ctx = E.ctx, sr = ctx.sampleRate, b = ctx.createBuffer(1, sr / 10, sr), d = b.getChannelData(0);
    for (let i = 0; i < d.length; i++) d[i] = Math.sin(i / 10) * 0.5;
    const wav = encodeWav(b, 0, 0.05);
    const back = await ctx.decodeAudioData(await wav.arrayBuffer());
    let err = 0; const bd = back.getChannelData(0);
    for (let i = 0; i < 100; i++) err = Math.max(err, Math.abs(bd[i * 20] - d[i * 20]));
    const v = cloneVoice(DEFAULT_VOICE);
    const off = ['filter', 'eq', 'formant', 'distortion', 'chorus', 'flanger', 'echo', 'reverb'].every((k) => !moduleActive(k, v));
    const on = moduleActive('reverb', { ...v, reverb: 0.2 }) && moduleActive('filter', { ...v, lowCut: 400 }) && moduleActive('eq', { ...v, eq: [0, 2, 0, 0, 0] });
    return { size: wav.size, len: back.length, expect: Math.floor(sr * 0.05), err, off, on };
  });
  check('unit: WAV encoder round trip (16-bit)', u.len === u.expect && u.err < 0.001, JSON.stringify(u));
  check('unit: effect activity rules', u.off && u.on);

  // ---------- engine: inactive effects are out of the audio path ----------
  const by = await ev(async () => {
    const { act, E } = await import('./app.js');
    act.applyPreset('natural', true); await new Promise((r) => setTimeout(r, 400));
    const natural = [...E.live].sort().join();
    act.applyPreset('cave', true); await new Promise((r) => setTimeout(r, 50));
    const cave = [...E.live].sort().join();
    act.applyPreset('natural', true); await new Promise((r) => setTimeout(r, 50));
    const during = E.live.has('reverb'); // still fading out
    await new Promise((r) => setTimeout(r, 400));
    const after = [...E.live].sort().join();
    return { natural, cave, during, after };
  });
  check('perf: Natural voice runs only the effects it needs', by.natural === 'compressor,eq', JSON.stringify(by));
  check('perf: effects join instantly and leave after fading out', by.cave.includes('reverb') && by.during && by.after === 'compressor,eq');

  // ---------- bug: preset picked during a preview was reverted when the preview ended ----------
  const pv = await ev(async () => {
    const { act, E, S, UI } = await import('./app.js');
    const ctx = E.ctx, b = ctx.createBuffer(1, ctx.sampleRate * 0.5, ctx.sampleRate);
    E.testClip = b; UI.testClip = true;
    act.applyPreset('natural', true);
    const p = E.previewVoice(S.voice);
    await new Promise((r) => setTimeout(r, 100));
    act.applyPreset('monster', true);
    await p;
    return { engine: E.voice.pitch, state: S.voice.pitch };
  });
  check('bug: preset chosen during a preview stays active', pv.engine === -9 && pv.state === -9, JSON.stringify(pv));

  // ---------- bug: rapid presses with "Restart" slipped past the play mode while decoding ----------
  const rp = await ev(async () => {
    const { E, S } = await import('./app.js');
    const s = { ...Object.values(S.sounds).find((x) => x.source.key === 'explosion'), id: 'race-test', mode: 'restart' };
    E.buffers.delete('synth:explosion');
    await Promise.all([E.play(s), E.play(s), E.play(s)]);
    const n = E.playing.filter((x) => x.id === 'race-test').length;
    E.stop('race-test');
    return n;
  });
  check('bug: "Restart" sounds never overlap, even when pressed during decoding', rp === 1, 'instances=' + rp);

  // ---------- runaway protection ----------
  const rw = await ev(async () => {
    const { E, S, act } = await import('./app.js');
    E.stopAll();
    const id = Object.values(S.sounds).find((x) => x.source.key === 'airhorn').id;
    for (let i = 0; i < 25; i++) act.padPress(id);
    await new Promise((r) => setTimeout(r, 300));
    const one = E.playing.filter((x) => x.id === id).length;
    E.opts.maxVoices = 6;
    const ids = Object.keys(S.sounds).slice(0, 12);
    for (const sid of ids) await act.playSound(sid);
    const total = E.playing.length;
    E.opts.maxVoices = 32; E.stopAll();
    return { one, total };
  });
  check('soundboard: 25 rapid presses play at most 4 copies', rw.one <= 4 && rw.one >= 1, JSON.stringify(rw));
  check('soundboard: total voices capped (oldest stops first)', rw.total <= 6);

  // ---------- trigger time for decoded sounds ----------
  const tt = await ev(async () => {
    const { E, S, act } = await import('./app.js');
    const ids = Object.keys(S.sounds).slice(0, 8);
    for (const sid of ids) await E.bufferFor(S.sounds[sid]);
    E.trig.warm.length = 0;
    for (let i = 0; i < 40; i++) { await act.playSound(ids[i % 8], { t0: performance.now() }); }
    E.stopAll();
    const w = E.trig.warm;
    return { avg: w.reduce((a, b) => a + b, 0) / w.length, max: Math.max(...w), n: w.length };
  });
  check('perf: decoded sound trigger < 20 ms (software)', tt.max < 20, `avg ${tt.avg.toFixed(2)} ms, max ${tt.max.toFixed(2)} ms over ${tt.n}`);

  // ---------- round-trip measurement tool against a known 100 ms loop ----------
  const lt = await ev(async () => {
    const { E } = await import('./app.js');
    const c = E.ctx, d = c.createDelay(1); d.delayTime.value = 0.1;
    E.micSrc?.disconnect();
    E.monitorLimit.connect(d); d.connect(E.inputGain);
    E._loopTest = true;
    try { const m = await E.measureRoundTrip(5); return { ...m, sr: c.sampleRate }; }
    catch (e) { return { error: e.message }; }
    finally { E.monitorLimit.disconnect(d); d.disconnect(); E._loopTest = false; E.micSrc?.connect(E.inputGain); }
  });
  // Web Audio may add one 128-frame block to a feedback loop like this test's; nothing else may add delay.
  // (2.0.0 measured 106-109 ms here: Chromium's compressor lookahead in the output limiter.)
  const block = (128 / lt.sr) * 1000;
  check('latency: loopback tool measures a known delay exactly (no hidden delay in the output path)', lt.ms >= 99.5 && lt.ms <= 100 + block + 0.5, `measured ${lt.ms?.toFixed(2)} ms for a 100 ms loop (allowed up to ${(100 + block + 0.5).toFixed(2)})`);

  // ---------- bug: every slider move rebuilt the whole top bar (stutter while dragging) ----------
  const tb = await ev(async () => {
    const { act } = await import('./app.js');
    const first = document.querySelector('#topbar > *');
    for (let i = 0; i < 20; i++) act.setAudio({ master: 0.5 + i / 100, intensity: 1 - i / 100 });
    return document.querySelector('#topbar > *') === first;
  });
  check('bug: dragging volume sliders does not rebuild the top bar', tb);

  // ---------- bug: changing the audio buffer while recording silently destroyed the recording ----------
  const br = await ev(async () => {
    const { act, E, S } = await import('./app.js');
    S.settings.recSource = 'board';
    await act.startRecording();
    await act.setBuffer(512);
    const st = E.recState;
    await act.stopRecording();
    return st;
  });
  check('bug: audio buffer cannot be changed during a recording', br === 'recording', 'state after change: ' + br);

  // ---------- bug: unplugging the mic during a recording kept recording silence ----------
  const ml = await ev(async () => {
    const { act, E, S } = await import('./app.js');
    const { recordings } = await import('./store.js');
    if (!E.micOn) await act.startMic();
    S.settings.recSource = 'voice';
    const n0 = (await recordings.all()).length;
    await act.startRecording();
    await new Promise((r) => setTimeout(r, 600));
    E.stream.getAudioTracks()[0].dispatchEvent(new Event('ended')); // what Chromium fires when the device goes away
    await new Promise((r) => setTimeout(r, 1500));
    const n1 = (await recordings.all()).length;
    return { state: E.recState, saved: n1 - n0, mic: E.micOn, banner: document.getElementById('banner').textContent };
  });
  check('bug: mic disconnect stops and saves the recording and offers a fix', ml.state === 'idle' && ml.saved === 1 && !ml.mic && /disconnected/i.test(ml.banner), JSON.stringify(ml));
  await page.click('.topbar >> text=Start mic');
  await page.waitForSelector('.topbar >> text=Mic live');

  // ---------- bug: stale hotkey capture grabbed the next key after the dialog closed ----------
  await page.click('.nav-item[data-view="board"]');
  await page.click('.pad:has-text("Boing")', { button: 'right' });
  await page.click('.menu >> text=Edit…');
  await page.locator('dialog[open]').getByRole('button', { name: 'Set key' }).click();
  await page.locator('dialog[open] [aria-label="Close"]').click();
  await page.waitForTimeout(150);
  await page.keyboard.press('KeyK');
  await page.waitForTimeout(150);
  const cap = await ev(async () => { const { S, UI } = await import('./app.js'); return { capture: UI.capture, boing: Object.values(S.sounds).find((s) => s.name === 'Boing')?.hotkey, kBound: Object.values(S.sounds).some((s) => s.hotkey === 'K') }; });
  check('bug: closing a dialog cancels hotkey capture', !cap.capture && !cap.kBound, JSON.stringify(cap));

  // ---------- bug: confirmations used to close the dialog underneath ----------
  await page.click('.pad:has-text("Boing")', { button: 'right' });
  await page.click('.menu >> text=Edit…');
  await page.locator('dialog[open]').getByRole('button', { name: 'Set key' }).click();
  await page.keyboard.press('Numpad1'); // already used by Air horn
  await page.waitForSelector('dialog[open] >> text=Key already used');
  const stacked = await page.locator('dialog[open]').count();
  await page.locator('dialog[open]').last().getByRole('button', { name: 'Cancel' }).click();
  const after = await page.locator('dialog[open]').count();
  check('bug: confirmation stacks on top of the edit dialog and closes alone', stacked === 2 && after === 1, `open: ${stacked} then ${after}`);
  await page.locator('dialog[open] [aria-label="Close"]').click();

  // ---------- bug: "null" text rendered in the top bar, quick access and dialogs ----------
  const nulls = [];
  for (const v of ['home', 'changer', 'studio', 'board', 'library', 'recorder', 'presets', 'profiles', 'privacy', 'settings']) {
    await page.click(`.nav-item[data-view="${v}"]`);
    await page.waitForTimeout(120);
    const n = await ev(() => { const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT); const out = []; while (w.nextNode()) if (/^\s*(null|undefined|NaN|\[object Object\])\s*$/.test(w.currentNode.textContent)) out.push(w.currentNode.parentElement?.className || '?'); return out; });
    if (n.length) nulls.push(v + ': ' + n.join(','));
  }
  await page.click('[aria-label="Quick access mode (small window on top)"]');
  const nc = await ev(() => /(^|\s)(null|undefined)(\s|$)/.test(document.getElementById('compact').innerText));
  await page.click('[aria-label="Exit quick access mode"]');
  check('bug: no "null"/"undefined" text on any page or quick access', !nulls.length && !nc, nulls.join(' | '));

  // ---------- bug: folder dropdown squeezed recording names to zero width ----------
  await page.click('.nav-item[data-view="recorder"]');
  await page.locator('.view').getByRole('button', { name: 'Record', exact: true }).click();
  await page.waitForTimeout(800);
  await page.click('text=Stop & save');
  await page.waitForSelector('.list .item .title');
  const tw = await ev(() => document.querySelector('.list .item .title').getBoundingClientRect().width);
  check('bug: recording names stay readable next to the folder menu', tw > 80, tw + ' px');

  // ---------- bug: locking the vault mid-operation left it unlocked afterwards ----------
  const vb = await ev(async () => {
    const { vault } = await import('./vault.js');
    const { lockVault } = await import('./privacy.js');
    vault.key = 'fake-key-for-test'; vault.busy = 1;
    const r = lockVault();
    const stillUnlocked = vault.unlocked;
    vault.busy = 0; vault.key = null;
    return { r, stillUnlocked };
  });
  check('bug: vault cannot be locked while an encryption task runs', vb.r === false && vb.stillUnlocked, JSON.stringify(vb));

  // ---------- bug: a recording meant to be encrypted was saved in plain text if the vault locked meanwhile ----------
  await page.click('.nav-item[data-view="privacy"]');
  await page.locator('.view').getByRole('button', { name: 'Set up vault', exact: true }).click();
  await page.locator('dialog[open] input[type=password]').nth(0).fill('regression pw 1');
  await page.locator('dialog[open] input[type=password]').nth(1).fill('regression pw 1');
  await page.locator('dialog[open]').getByRole('button', { name: 'Create vault' }).click();
  await page.waitForSelector('.toast:has-text("Vault created")', { timeout: 15000 });
  const before = await ev(async () => (await (await import('./store.js')).recordings.all()).length);
  await ev(async () => { const { S } = await import('./app.js'); S.settings.protectNewRecs = true; });
  await page.click('.nav-item[data-view="recorder"]');
  await page.locator('.view').getByRole('button', { name: 'Record', exact: true }).click();
  await page.waitForTimeout(700);
  await ev(async () => (await import('./vault.js')).vault.lock());
  await page.click('text=Stop & save');
  await page.waitForSelector('dialog[open] >> text=Unlock vault');
  await page.locator('dialog[open]').getByRole('button', { name: 'Cancel' }).click();
  await page.waitForSelector('dialog[open] >> text=Save it without encryption?');
  await page.locator('dialog[open]').getByRole('button', { name: 'Cancel' }).click();
  await page.waitForTimeout(400);
  const afterRecs = await ev(async () => (await (await import('./store.js')).recordings.all()).length);
  check('bug: protected recording is never saved unencrypted without asking', afterRecs === before, `${before} -> ${afterRecs}`);

  // ---------- bug: argon2 blocked the UI thread for ~0.4 s ----------
  const lag = await ev(async () => {
    const { deriveKey, randomBytes } = await import('./vault.js');
    let maxGap = 0, last = performance.now(), run = true;
    const tick = () => { const n = performance.now(); maxGap = Math.max(maxGap, n - last); last = n; if (run) setTimeout(tick, 5); };
    tick();
    const t0 = performance.now();
    await deriveKey('some password', randomBytes(16));
    const took = performance.now() - t0;
    run = false;
    return { took, maxGap };
  });
  check('perf: unlocking (Argon2id 64 MiB) keeps the UI responsive', lag.maxGap < 60, `KDF ${lag.took.toFixed(0)} ms, longest UI stall ${lag.maxGap.toFixed(0)} ms`);

  await browser.close(); server.close();
  for (const r of results) console.log(`${r.ok ? 'PASS' : 'FAIL'}  ${r.name}${r.detail ? '  (' + r.detail + ')' : ''}`);
  const real = errors.filter((e) => !/setSinkId/.test(e));
  if (real.length) console.log('PAGE ERRORS:\n' + real.join('\n'));
  require('fs').writeFileSync(require('path').join(__dirname, 'regression-result.json'), JSON.stringify({ results, errors: real, ranAt: new Date().toISOString() }, null, 2));
  const failed = results.filter((r) => !r.ok).length;
  console.log(`${results.length - failed}/${results.length} passed`);
  process.exit(failed || real.length ? 1 : 0);
})().catch((e) => { console.error('FAIL:', e.message); process.exit(1); });
