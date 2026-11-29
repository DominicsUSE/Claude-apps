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
  bench('Core: pitch shift (balanced window)', procs['vox-core'], { windowMs: 35 }, { pitch: Math.pow(2, 5 / 12), gateDb: -52 }),
  bench('Core: pitch + robot + whisper + crush', procs['vox-core'], { windowMs: 35 }, { pitch: 0.7, ring: 0.8, whisper: 0.5, crush: 0.5, gateDb: -52 }),
  bench('Compressor (vox-dyn)', procs['vox-dyn'], { thr: -20, ratio: 4 }, null, 2, 2),
  bench('Output limiter (vox-dyn, soft ceiling)', procs['vox-dyn'], { thr: -4, ratio: 20, clip: true, ceiling: -3 }, null, 2, 2),
];
const hw = require('os').cpus()[0].model;
console.log('CPU: ' + hw);
for (const r of rows) console.log(`${r.name.padEnd(42)} ${String(r.usPerBlock).padStart(7)} µs/block  ${String(r.budgetPct).padStart(6)}% of the 2.667 ms budget`);
fs.writeFileSync(path.join(__dirname, 'dsp-bench-result.json'), JSON.stringify({ cpu: hw, sampleRate: SR, block: N, rows, ranAt: new Date().toISOString() }, null, 2));

// correctness: a 200 Hz tone shifted by an octave must land at 400 Hz / 100 Hz. Granular pitch
// shifting puts its strongest component at the target or one grain rate (|ratio-1|*sr/window) beside it,
// so the check accepts target +/- grain rate. Found by a Goertzel scan, 40-1000 Hz in 1 Hz steps.
function pitchOf(ratio) {
  const p = new procs['vox-core']({ processorOptions: { windowMs: 35 } });
  p.onMsg({ pitch: ratio });
  const inp = [[new Float32Array(N)]], out = [[new Float32Array(N), new Float32Array(N)]];
  const rec = [];
  let ph = 0;
  for (let b = 0; b < 600; b++) {
    for (let i = 0; i < N; i++) inp[0][0][i] = Math.sin((ph += (2 * Math.PI * 200) / SR));
    p.process(inp, out);
    if (b >= 200) for (let i = 0; i < N; i++) rec.push(out[0][0][i]);
  }
  let best = 0, bf = 0;
  for (let f = 40; f <= 1000; f++) {
    let s1 = 0, s2 = 0; const c = 2 * Math.cos((2 * Math.PI * f) / SR);
    for (const x of rec) { const s0 = x + c * s1 - s2; s2 = s1; s1 = s0; }
    const pw = s1 * s1 + s2 * s2 - c * s1 * s2;
    if (pw > best) { best = pw; bf = f; }
  }
  return bf;
}
const W = Math.round((SR * 35) / 1000), grain = (r) => (Math.abs(r - 1) * SR) / W;
const up = pitchOf(2), down = pitchOf(0.5), same = pitchOf(1);
console.log(`Pitch check: 200 Hz -> ${up} Hz (x2, target 400 +/- ${grain(2).toFixed(1)}), ${down} Hz (x0.5, target 100 +/- ${grain(0.5).toFixed(1)}), ${same} Hz (x1)`);
const ok = Math.abs(up - 400) <= grain(2) + 2 && Math.abs(down - 100) <= grain(0.5) + 2 && Math.abs(same - 200) <= 1;
if (!ok) { console.error('PITCH FAIL'); process.exit(1); }
console.log('DSP OK');
