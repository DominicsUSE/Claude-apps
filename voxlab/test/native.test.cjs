// Native engine tests that run on any OS: the command protocol, and the C++ voice processing checked
// offline (no audio device). Live WASAPI tests run on Windows in test/native-live.cjs.
// Run: node native/build.cjs --host && node test/native.test.cjs
const { spawn, execFileSync } = require('child_process');
const fs = require('fs'), os = require('os'), path = require('path');
const BIN = path.join(__dirname, '..', 'native', 'bin', process.platform === 'win32' ? 'voxlab-audio.exe' : 'voxlab-audio-host');
const SR = 48000;
const results = [];
const check = (name, ok, detail = '') => results.push({ name, ok: !!ok, detail });
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'voxlab-native-'));

function run(input, params = []) {
  const inF = path.join(tmp, 'in.f32'), outF = path.join(tmp, 'out.f32');
  fs.writeFileSync(inF, Buffer.from(new Float32Array(input).buffer));
  execFileSync(BIN, ['--process', inF, outF, String(SR), ...params]);
  const b = fs.readFileSync(outF);
  const st = new Float32Array(b.buffer, b.byteOffset, b.length / 4);
  const L = new Float32Array(st.length / 2), R = new Float32Array(st.length / 2);
  for (let i = 0; i < L.length; i++) { L[i] = st[2 * i]; R[i] = st[2 * i + 1]; }
  return { L, R };
}
const sine = (f, sec, amp = 0.5) => Array.from({ length: Math.round(SR * sec) }, (_, i) => amp * Math.sin((2 * Math.PI * f * i) / SR));
const rms = (a, from = 0, to = a.length) => { let s = 0; for (let i = from; i < to; i++) s += a[i] * a[i]; return Math.sqrt(s / Math.max(1, to - from)); };
const db = (x) => 20 * Math.log10(Math.max(1e-9, x));
const peakIdx = (a, from = 0, to = a.length) => { let m = 0, k = -1; for (let i = from; i < to; i++) if (Math.abs(a[i]) > m) { m = Math.abs(a[i]); k = i; } return k; };
function goertzelPeak(a, from) {
  let best = 0, bf = 0;
  for (let f = 40; f <= 1000; f++) { let s1 = 0, s2 = 0; const c = 2 * Math.cos((2 * Math.PI * f) / SR); for (let i = from; i < a.length; i++) { const s0 = a[i] + c * s1 - s2; s2 = s1; s1 = s0; } const p = s1 * s1 + s2 * s2 - c * s1 * s2; if (p > best) { best = p; bf = f; } }
  return bf;
}
const clean = ['noiseReduction=0', 'compression=0', 'limiter=0'];

(async () => {
  // ---------- protocol ----------
  const proc = spawn(BIN, [], { stdio: ['pipe', 'pipe', 'inherit'] });
  const events = [];
  let buf = '';
  proc.stdout.on('data', (d) => { buf += d; let i; while ((i = buf.indexOf('\n')) >= 0) { events.push(JSON.parse(buf.slice(0, i))); buf = buf.slice(i + 1); } });
  const send = (l) => proc.stdin.write(l + '\n');
  const waitFor = (pred, ms = 3000) => new Promise((res, rej) => { const t0 = Date.now(); const iv = setInterval(() => { const e = events.find(pred); if (e) { clearInterval(iv); res(e); } else if (Date.now() - t0 > ms) { clearInterval(iv); rej(new Error('timeout')); } }, 20); });
  await waitFor((e) => e.event === 'ready');
  send('ping');
  check('protocol: ready + ping', (await waitFor((e) => e.event === 'pong')).version);
  send('devices');
  const dev = await waitFor((e) => e.event === 'devices');
  check('protocol: devices answers with input and output lists', Array.isArray(dev.inputs) && Array.isArray(dev.outputs), `${dev.inputs.length} in, ${dev.outputs.length} out`);
  send('set pitch 3 eq 1,2,3,4,5 order eq,filter mode ptt');
  send('set bogus 1');
  check('protocol: invalid settings are rejected with a message', /bogus/.test((await waitFor((e) => e.event === 'error' && /bogus/.test(e.message))).message));
  send('set eq 1,2');
  check('protocol: malformed values are rejected', !!(await waitFor((e) => e.event === 'error' && /eq/.test(e.message)).catch(() => null)));
  if (process.platform !== 'win32') { send('start default default lowlat 0'); check('protocol: start explains it needs Windows (non-Windows host)', /Windows/.test((await waitFor((e) => e.event === 'error' && /Windows/.test(e.message))).message)); }
  send('quit');
  await new Promise((r) => proc.on('exit', r));
  check('protocol: quits cleanly', true);

  // ---------- voice processing (offline) ----------
  const imp = new Array(SR / 2).fill(0); imp[1000] = 0.8;
  let o = run(imp, ['pitch=0', ...clean]);
  const lag = peakIdx(o.L) - 1000;
  check('dsp: a voice without pitch shifting adds no delay', lag >= 0 && lag <= 2, `impulse moved ${lag} samples`);
  o = run(imp, ['compression=0.3', 'noiseReduction=0', 'clarity=0.2']); // Natural
  check('dsp: Natural voice (EQ + compressor) adds no delay', Math.abs(peakIdx(o.L) - 1000) <= 3, `${peakIdx(o.L) - 1000} samples`);

  for (const [ratio, st, target] of [[2, 12, 400], [0.5, -12, 100]]) {
    o = run(sine(200, 2), [`pitch=${st}`, ...clean]);
    const grain = (Math.abs(ratio - 1) * SR) / Math.round(SR * 0.035);
    const f = goertzelPeak(o.L, SR / 2);
    check(`dsp: pitch ${st > 0 ? '+' : ''}${st} semitones moves 200 Hz to ${target} Hz`, Math.abs(f - target) <= grain + 2, `${f} Hz (granular tolerance ${grain.toFixed(1)} Hz)`);
  }

  o = run(sine(440, 1, 2.0), ['limiter=1', 'limitDb=-3', 'noiseReduction=0', 'compression=0']);
  const pk = Math.max(...o.L.slice(SR / 4).map(Math.abs));
  check('dsp: limiter keeps a +6 dBFS input under its ceiling (-2.5 dBFS)', db(pk) <= -2.4, `peak ${db(pk).toFixed(2)} dBFS`);

  o = run(sine(440, 1, 0.5), ['changerOn=0', 'pitch=7', 'ring=1', ...clean]);
  check('dsp: changer off passes the clean voice', Math.abs(db(rms(o.L, SR / 2)) - db(rms(sine(440, 1, 0.5)) * Math.cos(Math.PI / 4))) < 0.5, `${db(rms(o.L, SR / 2)).toFixed(2)} dB`);

  const quiet = Array.from({ length: SR }, () => (Math.random() * 2 - 1) * 0.0003); // about -76 dBFS
  o = run(quiet, ['noiseReduction=1', 'compression=0', 'limiter=0']);
  check('dsp: noise gate silences quiet background noise', db(rms(o.L, SR / 2)) < -100, `${db(rms(o.L, SR / 2)).toFixed(1)} dBFS`);

  const two = sine(100, 1, 0.3).map((v, i) => v + 0.3 * Math.sin((2 * Math.PI * 1000 * i) / SR));
  o = run(two, ['lowCut=400', 'highCut=3200', ...clean]);
  const g = (a, f) => { let s1 = 0, s2 = 0; const c = 2 * Math.cos((2 * Math.PI * f) / SR); for (let i = SR / 2; i < a.length; i++) { const s0 = a[i] + c * s1 - s2; s2 = s1; s1 = s0; } return Math.sqrt(s1 * s1 + s2 * s2 - c * s1 * s2); };
  const att = db(g(o.L, 1000)) - db(g(o.L, 100));
  check('dsp: telephone filter cuts 100 Hz far below 1 kHz', att > 20, `100 Hz is ${att.toFixed(1)} dB below 1 kHz`);

  const imp2 = new Array(SR).fill(0); imp2[100] = 0.8;
  o = run(imp2, ['echo=1', 'delay=0.25', 'feedback=0.3', ...clean]);
  const e2 = peakIdx(o.L, 1000) - 100;
  check('dsp: echo repeats after the set delay (250 ms)', Math.abs(e2 - 0.25 * SR) <= 3, `${(e2 / SR * 1000).toFixed(2)} ms`);

  o = run(imp2, ['reverb=1', 'reverbSize=2', ...clean]);
  check('dsp: reverb leaves a tail', db(rms(o.L, SR / 2, SR)) > -80, `tail at 0.5-1 s: ${db(rms(o.L, SR / 2, SR)).toFixed(1)} dB`);

  o = run(sine(440, 0.5), ['muted=1', ...clean]);
  check('dsp: mute silences the output', db(rms(o.L, SR / 4)) < -100);
  o = run(sine(440, 0.5), ['mode=ptt', 'pttHeld=0', ...clean]);
  check('dsp: push-to-talk silences until the key is held', db(rms(o.L, SR / 4)) < -100);
  o = run(sine(440, 0.5), ['balance=-1', ...clean]);
  check('dsp: balance fully left leaves the right channel silent', db(rms(o.R, SR / 4)) < -80 && db(rms(o.L, SR / 4)) > -12);

  const heavy = ['pitch=-5', 'ring=0.5', 'whisper=0.3', 'crush=0.3', 'reverb=0.6', 'reverbSize=3', 'echo=0.4', 'chorus=0.5', 'flanger=0.4', 'distortion=0.3', 'bass=4', 'treble=3', 'lowCut=100', 'formant=-3', 'compression=0.6'];
  o = run(sine(220, 2), heavy);
  check('dsp: every effect at once produces finite, bounded audio', o.L.every((v) => Number.isFinite(v) && Math.abs(v) <= 1.001));

  const bench = JSON.parse(execFileSync(BIN, ['--bench', '20', String(SR), ...heavy]).toString());
  check('perf: all effects at once fit the real-time budget easily', bench.budgetPct < 25, `${bench.usPerBlock} µs per 128-frame block (${bench.budgetPct.toFixed(2)} % of 2.667 ms)`);

  fs.rmSync(tmp, { recursive: true, force: true });
  for (const r of results) console.log(`${r.ok ? 'PASS' : 'FAIL'}  ${r.name}${r.detail ? '  (' + r.detail + ')' : ''}`);
  fs.writeFileSync(path.join(__dirname, 'native-result.json'), JSON.stringify({ results, bench, platform: process.platform, ranAt: new Date().toISOString() }, null, 2));
  const failed = results.filter((r) => !r.ok).length;
  console.log(`${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
})().catch((e) => { console.error('FAIL:', e.message); process.exit(1); });
