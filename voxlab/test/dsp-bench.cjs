// Times the real audio-thread code (app/worklet.js) outside the browser.
// A 128-frame block at 48 kHz must finish within 2.667 ms to avoid dropouts.
// Run: node test/dsp-bench.cjs
const fs = require('fs'), path = require('path'), vm = require('vm');
const SR = 48000, N = 128, BLOCKS = 20000;
const procs = {};
const ctx = {
  sampleRate: SR, currentFrame: 0, Math, Float32Array, console,
  AudioWorkletProcessor: class { constructor() { this.port = { postMessage() {}, onmessage: null }; } },
  registerProcessor: (name, cls) => { procs[name] = cls; },
};
vm.runInNewContext(fs.readFileSync(path.join(__dirname, '..', 'app', 'worklet.js'), 'utf8'), ctx);

function bench(name, Cls, opts, setup, channelsIn = 1, channelsOut = 2) {
  const p = new Cls({ processorOptions: opts });
  if (setup) p.onMsg ? p.onMsg(setup) : Object.assign(p, setup), p.coef && p.coef();
  const inp = [[...Array(channelsIn)].map(() => new Float32Array(N))];
  const out = [[...Array(channelsOut)].map(() => new Float32Array(N))];
  let ph = 0;
  for (let b = 0; b < 500; b++) p.process(inp, out); // warm up the JIT
  let t = 0;
  for (let b = 0; b < BLOCKS; b++) {
    for (const ch of inp[0]) for (let i = 0; i < N; i++) ch[i] = Math.sin((ph += 0.05)) * 0.6;
    const t0 = process.hrtime.bigint();
    p.process(inp, out);
    t += Number(process.hrtime.bigint() - t0);
  }
  const us = t / BLOCKS / 1000;
  return { name, usPerBlock: +us.toFixed(2), budgetPct: +((us / ((N / SR) * 1e6)) * 100).toFixed(2) };
}
const rows = [
  bench('Core: clean voice (gate only)', procs['vox-core'], {}, { gateDb: -52 }),
  bench('Core: pitch shift (balanced)', procs['vox-core'], { xfadeMs: 2.5 }, { pitch: Math.pow(2, 5 / 12), gateDb: -52 }),
  bench('Core: pitch + robot + whisper + crush', procs['vox-core'], { xfadeMs: 2.5 }, { pitch: 0.7, ring: 0.8, whisper: 0.5, crush: 0.5, gateDb: -52 }),
  bench('Compressor (vox-dyn)', procs['vox-dyn'], { thr: -20, ratio: 4 }, null, 2, 2),
  bench('Output limiter (vox-dyn, soft ceiling)', procs['vox-dyn'], { thr: -4, ratio: 20, clip: true, ceiling: -3 }, null, 2, 2),
];
const hw = require('os').cpus()[0].model;
console.log('CPU: ' + hw);
for (const r of rows) console.log(`${r.name.padEnd(42)} ${String(r.usPerBlock).padStart(7)} µs/block  ${String(r.budgetPct).padStart(6)}% of the 2.667 ms budget`);
fs.writeFileSync(path.join(__dirname, 'dsp-bench-result.json'), JSON.stringify({ cpu: hw, sampleRate: SR, block: N, rows, ranAt: new Date().toISOString() }, null, 2));

// correctness: a 200 Hz tone shifted by an octave must land at 400 Hz / 100 Hz (Goertzel scan, 40-1000 Hz in
// 1 Hz steps), with most of its energy there (splices on matching waveform, so no grain-rate sidebands).
function run(ratio, signal, blocks = 600) {
  const p = new procs['vox-core']({ processorOptions: { xfadeMs: 2.5 } });
  p.onMsg({ pitch: ratio });
  const inp = [[new Float32Array(N)]], out = [[new Float32Array(N), new Float32Array(N)]];
  const rec = [], src = [];
  let n = 0, dsum = 0, dn = 0;
  for (let b = 0; b < blocks; b++) {
    for (let i = 0; i < N; i++) inp[0][0][i] = signal(n++);
    p.process(inp, out);
    if (b >= 200) { for (let i = 0; i < N; i++) { rec.push(out[0][0][i]); src.push(inp[0][0][i]); } dsum += p.sh.avg; dn++; }
  }
  return { rec, src, avgDelayMs: (dsum / dn / SR) * 1000 };
}
const goertzel = (rec, f) => { let s1 = 0, s2 = 0; const c = 2 * Math.cos((2 * Math.PI * f) / SR); for (const x of rec) { const s0 = x + c * s1 - s2; s2 = s1; s1 = s0; } return s1 * s1 + s2 * s2 - c * s1 * s2; };
function pitchOf(ratio) {
  const { rec } = run(ratio, (n) => Math.sin((2 * Math.PI * 200 * n) / SR));
  let best = 0, bf = 0, total = 0;
  const pw = [];
  for (let f = 40; f <= 1000; f++) { const v = goertzel(rec, f); pw[f] = v; total += v; if (v > best) { best = v; bf = f; } }
  let near = 0;
  for (let f = bf - 6; f <= bf + 6; f++) near += pw[f] || 0;
  return { f: bf, purity: near / total };
}
const up = pitchOf(2), down = pitchOf(0.5), same = pitchOf(1);
console.log(`Pitch check: 200 Hz -> ${up.f} Hz (x2, ${(up.purity * 100).toFixed(1)}% of energy within 6 Hz), ${down.f} Hz (x0.5, ${(down.purity * 100).toFixed(1)}%), ${same.f} Hz (x1)`);
let ok = Math.abs(up.f - 400) <= 3 && Math.abs(down.f - 100) <= 3 && Math.abs(same.f - 200) <= 1 && up.purity > 0.8 && down.purity > 0.8;

// latency: average delay of the shifter on voice-like signals (sawtooth-ish harmonics with slow vibrato)
// at typical speaking pitches, +/-5 and +/-12 semitones. Must stay under 10 ms.
const voice = (f0) => { let ph = 0; return (n) => { ph += (2 * Math.PI * f0 * (1 + 0.02 * Math.sin((2 * Math.PI * 5 * n) / SR))) / SR; let v = 0; for (let k = 1; k <= 12; k++) v += Math.sin(k * ph) / k; return 0.3 * v; }; };
const lat = [];
for (const f0 of [100, 150, 220]) for (const st of [-12, -5, 5, 12]) lat.push({ f0, st, ms: +run(Math.pow(2, st / 12), voice(f0)).avgDelayMs.toFixed(2) });
// the same delay measured from outside: voice "syllables" (80 ms on, 120 ms off); cross-correlating the input and
// output envelopes gives the real delay without trusting the shifter's own report
const syll = (f0) => { const v = voice(f0); return (n) => { const t = (n % (SR * 0.2)) / SR; const e = t < 0.01 ? Math.sin((Math.PI / 2) * t / 0.01) ** 2 : t < 0.08 ? 1 : t < 0.09 ? Math.cos((Math.PI / 2) * (t - 0.08) / 0.01) ** 2 : 0; return v(n) * e; }; };
function envDelayMs(input, output) {
  const env = (x) => { const e = new Float32Array(x.length); let v = 0; for (let i = 0; i < x.length; i++) { v += (Math.abs(x[i]) - v) * 0.01; e[i] = v; } return e; };
  const a = env(input), b = env(output);
  let best = -1, bl = 0;
  for (let lag = 0; lag <= Math.round(SR * 0.03); lag++) { let xy = 0; for (let i = 0; i < a.length - lag; i++) xy += a[i] * b[i + lag]; if (xy > best) { best = xy; bl = lag; } }
  return (bl / SR) * 1000;
}
for (const l of lat) { const r = run(Math.pow(2, l.st / 12), syll(l.f0), 800); l.measured = +envDelayMs(r.src, r.rec).toFixed(2); }
console.log('Measured from the envelope (ms): ' + lat.map((x) => `${x.f0} Hz ${x.st > 0 ? '+' : ''}${x.st}: ${x.measured}`).join(', '));
const worst = Math.max(...lat.map((x) => Math.max(x.ms, x.measured)));
console.log('Pitch shifter delay (ms): ' + lat.map((x) => `${x.f0} Hz ${x.st > 0 ? '+' : ''}${x.st}: ${x.ms}`).join(', '));
console.log(`Worst: ${worst.toFixed(2)} ms (was 17.5 ms average with the 35 ms window)`);
if (worst >= 10) ok = false;
const res = JSON.parse(fs.readFileSync(path.join(__dirname, 'dsp-bench-result.json'), 'utf8'));
res.pitch = { up, down, same: same.f, delay: lat, worstDelayMs: worst };
fs.writeFileSync(path.join(__dirname, 'dsp-bench-result.json'), JSON.stringify(res, null, 2));
if (!ok) { console.error('PITCH FAIL'); process.exit(1); }
console.log('DSP OK');
