// Desktop performance benchmark (real Electron app, fake microphone, virtual display).
// CPU and memory come from Electron's app.getAppMetrics(); timings from performance.now().
// Run: xvfb-run -a node test/bench.cjs
const { _electron: electron } = require('playwright');
const fs = require('fs'), os = require('os'), path = require('path');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'voxlab-bench-'));
  const t0 = Date.now();
  const app = await electron.launch({ executablePath: require('electron'), args: [path.join(__dirname, '..'), '--use-fake-device-for-media-stream', '--no-sandbox', '--user-data-dir=' + dataDir] });
  const win = await app.firstWindow();
  await win.waitForSelector('.view h1', { timeout: 30000 });
  const launchMs = Date.now() - t0;
  await win.waitForFunction(() => performance.getEntriesByName('voxlab-ready').length > 0, null, { timeout: 30000 });
  const readyMs = await win.evaluate(() => performance.getEntriesByName('voxlab-ready')[0].startTime);
  await win.click('text=Skip tour');
  const metrics = () => app.evaluate(({ app: a }) => a.getAppMetrics().map((m) => ({ type: m.type, name: m.name || m.serviceName || '', cpu: m.cpu.percentCPUUsage, mem: m.memory.workingSetSize })));
  async function cpuOver(ms) {
    await metrics(); // resets the CPU counters
    await sleep(ms);
    const m = await metrics();
    const by = {};
    for (const x of m) { const k = x.type === 'Utility' ? 'Utility:' + x.name : x.type; by[k] = (by[k] || 0) + x.cpu; }
    return { totalCpu: +m.reduce((a, b) => a + b.cpu, 0).toFixed(1), byProcess: Object.fromEntries(Object.entries(by).map(([k, v]) => [k, +v.toFixed(1)])), memMB: +(m.reduce((a, b) => a + b.mem, 0) / 1024).toFixed(0) };
  }
  const E = (fn, arg) => win.evaluate(fn, arg);
  const out = { hardware: { cpu: os.cpus()[0].model, cores: os.cpus().length, os: `${os.type()} ${os.release()}` }, launchMs, readyMs: readyMs && +readyMs.toFixed(0), scenarios: {} };

  out.scenarios['Idle (mic off)'] = await cpuOver(8000);
  await win.click('.topbar >> text=Start mic');
  await win.waitForSelector('.topbar >> text=Mic live');
  await E(async () => { const { act } = await import('./app.js'); act.applyPreset('natural', true); });
  out.scenarios['Mic on, Natural voice'] = await cpuOver(8000);
  await E(async () => { const { act } = await import('./app.js'); act.applyPreset('deep', true); });
  out.scenarios['Mic on, Deep (pitch shift)'] = await cpuOver(8000);
  await E(async () => { const { act } = await import('./app.js'); act.applyPreset('cave', true); });
  out.scenarios['Mic on, Cave (reverb + echo)'] = await cpuOver(8000);
  // 2.0 behaviour for comparison: every effect module stays in the path even when off
  await E(async () => { const { act, E: en } = await import('./app.js'); act.applyPreset('natural', true); await new Promise((r) => setTimeout(r, 400)); en._ub = en.updateBypass; en.updateBypass = () => {}; for (const k of ['filter', 'eq', 'formant', 'distortion', 'chorus', 'flanger', 'echo', 'reverb', 'compressor']) en.live.add(k); en.mods.reverb.size = 0; en.applyVoice({ ...en.voice, reverb: 0.0001 }); en.connectChain(); });
  out.scenarios['Mic on, Natural, all effects kept in path (2.0 behaviour)'] = await cpuOver(8000);
  await E(async () => { const { act, E: en } = await import('./app.js'); en.updateBypass = en._ub; en.live.clear(); act.applyPreset('natural', true); });
  await E(async () => { const { act, S } = await import('./app.js'); const ids = Object.keys(S.sounds); for (const id of ids.slice(0, 8)) { S.sounds[id].loop = true; await act.playSound(id); } });
  out.scenarios['Mic on + 8 looping sounds'] = await cpuOver(8000);
  await E(async () => { const { E: en, S } = await import('./app.js'); en.stopAll(); for (const s of Object.values(S.sounds)) s.loop = false; });

  // internal voice-path latency (mic input to the "send to" output), per preset, measured with a probe
  out.voicePathLatencyMs = await E(async () => {
    const { act, E: en } = await import('./app.js');
    const c = en.ctx, sr = c.sampleRate;
    const probe = new AudioWorkletNode(c, 'vox-core', { numberOfInputs: 1, numberOfOutputs: 1, outputChannelCount: [2], channelCount: 1, channelCountMode: 'explicit' });
    en.routedLimit.connect(probe);
    en.micSrc?.disconnect();
    const res = {};
    for (const id of ['natural', 'deep', 'robot', 'cave', 'boltz']) {
      act.applyPreset(id, true);
      await new Promise((r) => setTimeout(r, 600));
      const ms = await new Promise((resolve) => {
        let clickFrame = 0;
        probe.port.onmessage = (e) => {
          if (!e.data?.captured) return;
          const cap = e.data.captured, rel = Math.max(0, clickFrame - e.data.start), win = Math.round(sr * 0.08);
          let first = null, wsum = 0, esum = 0;
          for (let i = rel; i < Math.min(cap.length, rel + win); i++) {
            const en2 = cap[i] * cap[i];
            if (first == null && Math.abs(cap[i]) > 0.05) first = i;
            wsum += en2 * (i - rel); esum += en2;
          }
          resolve(first == null ? null : { first: +(((e.data.start + first - clickFrame) / sr) * 1000).toFixed(2), centroid: +((wsum / esum / sr) * 1000 + ((rel + e.data.start - clickFrame) / sr) * 1000).toFixed(2) });
        };
        probe.port.postMessage({ capture: true });
        const len = 64, b = c.createBuffer(1, len, sr), d = b.getChannelData(0);
        for (let i = 0; i < len; i++) d[i] = 0.9 * Math.sin((Math.PI * i) / len);
        const src = c.createBufferSource(); src.buffer = b; src.connect(en.inputGain);
        const when = c.currentTime + 0.2; clickFrame = Math.round(when * sr); src.start(when);
      });
      res[id] = ms;
    }
    en.routedLimit.disconnect(probe); en.micSrc?.connect(en.inputGain);
    act.applyPreset('natural', true);
    return res;
  });

  // page switching
  out.pageSwitchMs = await E(async () => {
    const { go } = await import('./app.js');
    const res = {};
    for (const v of ['home', 'changer', 'studio', 'board', 'library', 'recorder', 'presets', 'profiles', 'privacy', 'settings']) {
      const times = [];
      for (let i = 0; i < 3; i++) { const t = performance.now(); go(v); await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))); times.push(performance.now() - t); }
      res[v] = +(times.reduce((a, b) => a + b, 0) / times.length).toFixed(1);
    }
    return res;
  });

  // stress: 120 s of rapid preset switching, sound triggering and page switching
  const before = await E(async () => ({ heap: performance.memory?.usedJSHeapSize, nodes: document.getElementsByTagName('*').length }));
  const mBefore = (await metrics()).reduce((a, b) => a + b.mem, 0);
  const stress = await E(async () => {
    const { act, go, S, E: en } = await import('./app.js');
    const presets = ['natural', 'deep', 'robot', 'cave', 'chipmunk', 'radio', 'alien', 'boltz'];
    const pages = ['home', 'changer', 'board', 'studio', 'settings'];
    const ids = Object.keys(S.sounds);
    let longTasks = 0;
    const obs = new PerformanceObserver((l) => { longTasks += l.getEntries().length; });
    try { obs.observe({ type: 'longtask', buffered: false }); } catch {}
    const end = performance.now() + 120000;
    let n = 0, worst = 0;
    while (performance.now() < end) {
      const t = performance.now();
      act.applyPreset(presets[n % presets.length], true);
      if (n % 2 === 0) act.padPress(ids[n % ids.length]);
      if (n % 15 === 0) go(pages[(n / 15) % pages.length | 0]);
      worst = Math.max(worst, performance.now() - t);
      n++;
      await new Promise((r) => setTimeout(r, 150));
    }
    obs.disconnect();
    en.stopAll();
    const li = en.latencyInfo();
    return { actions: n, worstActionMs: +worst.toFixed(1), longTasks, underruns: li.playout?.underrunEvents ?? null, renderLoad: li.render };
  });
  await sleep(1500);
  const after = await E(async () => { if (window.gc) window.gc(); return { heap: performance.memory?.usedJSHeapSize, nodes: document.getElementsByTagName('*').length }; });
  const mAfter = (await metrics()).reduce((a, b) => a + b.mem, 0);
  out.stress = { ...stress, jsHeapMB: { before: +(before.heap / 1048576).toFixed(1), after: +(after.heap / 1048576).toFixed(1) }, domNodes: { before: before.nodes, after: after.nodes }, totalWorkingSetMB: { before: +(mBefore / 1024).toFixed(0), after: +(mAfter / 1024).toFixed(0) } };
  out.latencyInfo = await E(async () => { const { E: en } = await import('./app.js'); const li = en.latencyInfo(); return { sampleRate: li.sampleRate, bufferFrames: li.bufferFrames, baseMs: li.baseMs, outputMs: li.outputMs, inputMs: li.inputMs, playoutSupported: !!li.playout, renderCapacitySupported: !!li.render }; });
  await app.close();
  fs.rmSync(dataDir, { recursive: true, force: true });
  fs.writeFileSync(path.join(__dirname, 'bench-result.json'), JSON.stringify({ ...out, ranAt: new Date().toISOString() }, null, 2));
  console.log(JSON.stringify(out, null, 2));
})().catch((e) => { console.error('FAIL:', e.message); process.exit(1); });
