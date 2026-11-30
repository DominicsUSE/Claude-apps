// Live test of the native engine on Windows with real WASAPI devices. Meant for CI runners with a virtual
// audio cable (VB-CABLE: "CABLE Input" is a playback device whose sound comes back on the "CABLE Output"
// recording device), so the round trip runs through Windows' real audio stack with no hardware.
// Without audio devices it reports what Windows offers and exits as skipped.
// Run (Windows): node test/native-live.cjs
const { spawn } = require('child_process');
const fs = require('fs'), path = require('path');
const EXE = path.join(__dirname, '..', 'native', 'bin', 'voxlab-audio.exe');
const OUT = path.join(__dirname, 'native-live-result.json');

const results = [], runs = [];
const check = (name, ok, detail = '') => { results.push({ name, ok: !!ok, detail }); console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? '  (' + detail + ')' : ''}`); };

function helper() {
  const p = spawn(EXE, [], { stdio: ['pipe', 'pipe', 'inherit'], windowsHide: true });
  const events = [], waiters = [];
  let buf = '';
  p.stdout.on('data', (d) => {
    buf += d;
    let i;
    while ((i = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, i).trim(); buf = buf.slice(i + 1);
      if (!line) continue;
      let e; try { e = JSON.parse(line); } catch { console.log('non-JSON line:', line); continue; }
      events.push(e);
      for (const w of [...waiters]) if (w.pred(e)) { waiters.splice(waiters.indexOf(w), 1); clearTimeout(w.t); w.resolve(e); }
    }
  });
  const send = (s) => p.stdin.write(s + '\n');
  const wait = (pred, ms) => new Promise((resolve, reject) => {
    const hit = events.find(pred); if (hit) { events.splice(events.indexOf(hit), 1); return resolve(hit); }
    const w = { pred, resolve, t: setTimeout(() => { waiters.splice(waiters.indexOf(w), 1); reject(new Error('timeout')); }, ms) };
    waiters.push(w);
  });
  const collect = async (ms) => { const from = events.length; await new Promise((r) => setTimeout(r, ms)); return events.slice(from); };
  return { p, send, wait, collect, events };
}

async function run(h, label, input, output, mode, period, optional = false) {
  h.events.length = 0;
  h.send(`start ${input} ${output} ${mode} ${period}`);
  let e;
  try { e = await h.wait((x) => x.event === 'started' || x.event === 'error', 10000); } catch { e = { event: 'error', message: 'no answer' }; }
  if (e.event === 'error' && optional) { console.log(`INFO  ${label}: not available on this device: ${e.message}`); runs.push({ label, mode, period, unavailable: e.message }); return null; }
  if (e.event === 'error') { check(`${label}: starts`, false, e.message); runs.push({ label, mode, period, error: e.message }); return null; }
  const st = e;
  check(`${label}: starts`, true, `${st.rate} Hz, in ${st.input.periodFrames} frames ${st.input.mode}, out ${st.output.periodFrames} frames ${st.output.mode} (${st.output.periodMs.toFixed(2)} ms), out buffer ${st.output.bufferFrames}`);
  const evs = await h.collect(3200);
  const levels = evs.filter((x) => x.event === 'levels'), stats = evs.filter((x) => x.event === 'stats');
  check(`${label}: level events flow (about 30/s)`, levels.length > 60, `${levels.length} in 3.2 s`);
  check(`${label}: stats events flow`, stats.length >= 2, `${stats.length}`);
  const last = stats[stats.length - 1] || {};
  check(`${label}: audio thread keeps up`, last.loadMax != null && last.loadMax < 80, `load avg ${last.loadAvg?.toFixed(1)}%, peak ${last.loadMax?.toFixed(1)}%, input buffer ${last.bufferMs?.toFixed(2)} ms, output queue ${last.outputQueueMs?.toFixed(2)} ms`);
  check(`${label}: voice path measured with the device clocks`, last.voicePathMs > 0 && last.voicePathMs < 500, `PC clock ${last.voicePathMs?.toFixed(2)} ms, device clocks ${last.deviceVoicePathMs?.toFixed(2)} ms`);
  h.send('measure 7');
  let m;
  try { m = await h.wait((x) => x.event === 'measured' || x.event === 'error', 30000); } catch { m = { ok: false, message: 'no answer' }; }
  check(`${label}: round trip through the cable measured`, m.ok, m.ok ? `${m.ms.toFixed(2)} ms median (${m.min.toFixed(2)}-${m.max.toFixed(2)}, ${m.runs} runs); between devices ${m.deviceMs?.toFixed(2)} ms` : m.message);
  const after = await h.collect(1100);
  const s2 = after.filter((x) => x.event === 'stats').pop() || last;
  h.send('stop');
  try { await h.wait((x) => x.event === 'stopped', 5000); check(`${label}: stops cleanly`, true); } catch { check(`${label}: stops cleanly`, false); }
  runs.push({ label, mode, period, started: st, measured: m, stats: s2 });
  return { st, m, s2 };
}

(async () => {
  if (process.platform !== 'win32') { console.log('SKIP: Windows only'); process.exit(0); }
  if (!fs.existsSync(EXE)) { console.error('Build the helper first: node native/build.cjs'); process.exit(1); }
  const h = helper();
  const ready = await h.wait((e) => e.event === 'ready', 5000).catch(() => null);
  check('helper starts and says ready', ready);
  h.send('devices');
  const d = await h.wait((e) => e.event === 'devices' || e.event === 'error', 8000).catch(() => ({ event: 'error', message: 'no answer' }));
  if (d.event === 'error') { check('device list', false, d.message); }
  const inputs = d.inputs || [], outputs = d.outputs || [];
  console.log('Inputs:', inputs.map((x) => `${x.name} [${x.rate} Hz, ${x.channels} ch, shared min ${x.sharedMinFrames}, default ${x.sharedDefaultFrames}, exclusive min ${x.exclusiveMinFrames}]`).join('; ') || 'none');
  console.log('Outputs:', outputs.map((x) => `${x.name} [${x.rate} Hz, ${x.channels} ch, shared min ${x.sharedMinFrames}, default ${x.sharedDefaultFrames}, exclusive min ${x.exclusiveMinFrames}]`).join('; ') || 'none');
  const capIn = inputs.find((x) => /CABLE Output/i.test(x.name)), capOut = outputs.find((x) => /CABLE Input/i.test(x.name));
  let skipped = false;
  if (!capIn || !capOut) {
    skipped = true;
    console.log('SKIP live stream tests: no VB-CABLE loopback on this machine.');
  } else {
    check('loopback cable found', true, `${capOut.name} -> ${capIn.name}`);
    await run(h, 'low-latency shared, smallest period', capIn.id, capOut.id, 'lowlat', 0);
    await run(h, 'standard shared', capIn.id, capOut.id, 'shared', 0);
    await run(h, 'exclusive, smallest period', capIn.id, capOut.id, 'exclusive', 0, true);
    await run(h, 'exclusive, 128 frames', capIn.id, capOut.id, 'exclusive', 128, true);
    // Settings change while running must not glitch the stream.
    h.events.length = 0;
    h.send(`start ${capIn.id} ${capOut.id} lowlat 0`);
    const s = await h.wait((x) => x.event === 'started' || x.event === 'error', 10000).catch(() => ({ event: 'error', message: 'no answer' }));
    if (s.event === 'started') {
      for (let i = 0; i < 40; i++) { h.send(`set pitch ${(i % 13) - 6} reverb ${(i % 5) / 5} echo ${(i % 3) / 3} changerOn 1`); await new Promise((r) => setTimeout(r, 25)); }
      const evs = await h.collect(1500);
      const errs = evs.filter((x) => x.event === 'error' || x.event === 'lost');
      check('settings changes while running: no errors', errs.length === 0, errs.map((x) => x.message).join(' / '));
      h.send('stop'); await h.wait((x) => x.event === 'stopped', 5000).catch(() => {});
    }
  }
  h.send('quit');
  const code = await new Promise((r) => { h.p.on('exit', r); setTimeout(() => { h.p.kill(); r('killed'); }, 3000); });
  check('helper quits on request', code === 0, `exit ${code}`);
  const passed = results.filter((r) => r.ok).length;
  fs.writeFileSync(OUT, JSON.stringify({ skipped, inputs, outputs, runs, passed, total: results.length, results }, null, 2));
  console.log(`${passed}/${results.length} passed${skipped ? ' (live stream tests skipped)' : ''}`);
  process.exit(passed === results.length ? 0 : 1);
})().catch((e) => { console.error(e); process.exit(1); });
