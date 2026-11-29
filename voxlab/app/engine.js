// VoxLab audio engine. Independent from the UI: the UI only calls methods and listens to events.
//
// mic -> inputGain -> core worklet -> [wet: effect chain] + [dry] -> volume -> balance -> talk gate -> voiceOut
// voiceOut -> routed bus (the "send to" output device, e.g. a virtual cable for Discord)
// voiceOut -> monitor bus (your headphones), only when "hear myself" is on
// soundboard -> board master -> routed bus and (optionally) monitor bus
// previews -> monitor bus only, never sent to other apps
import { renderSound } from './synth.js';

export const DEFAULT_ORDER = ['filter', 'eq', 'formant', 'distortion', 'chorus', 'flanger', 'echo', 'reverb', 'compressor'];
export const MODULE_NAMES = {
  filter: 'Tone filter', eq: 'Equalizer', formant: 'Formant', distortion: 'Distortion', chorus: 'Chorus',
  flanger: 'Flanger', echo: 'Echo / delay', reverb: 'Reverb', compressor: 'Compressor',
};
export const EQ_BANDS = [80, 250, 1000, 3000, 8000];
export const DEFAULT_VOICE = {
  pitch: 0, formant: 0, bass: 0, treble: 0, clarity: 0, eq: [0, 0, 0, 0, 0], lowCut: 20, highCut: 20000,
  distortion: 0, chorus: 0, flanger: 0, echo: 0, delay: 0.25, feedback: 0.35, reverb: 0, reverbSize: 2.2,
  compression: 0.3, ring: 0, ringFreq: 40, whisper: 0, crush: 0, volume: 1, balance: 0, order: [...DEFAULT_ORDER],
};
export const cloneVoice = (v) => ({ ...DEFAULT_VOICE, ...v, eq: [...(v.eq || DEFAULT_VOICE.eq)], order: fixOrder(v.order) });
function fixOrder(o) {
  const list = Array.isArray(o) ? o.filter((m) => DEFAULT_ORDER.includes(m)) : [];
  for (const m of DEFAULT_ORDER) if (!list.includes(m)) list.push(m);
  return list;
}

const LATENCY = { low: 'interactive', balanced: 'balanced', stable: 'playback' };
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const toDb = (x) => (x > 0 ? 20 * Math.log10(x) : -120);

export class Engine extends EventTarget {
  constructor() {
    super();
    this.ctx = null;
    this.voice = cloneVoice(DEFAULT_VOICE);
    this.opts = {
      changerOn: true, intensity: 1, mode: 'open', vadDb: -45, noiseReduction: true, muted: false, pttHeld: false,
      monitor: false, monitorVol: 0.8, boardVol: 0.8, boardMonitor: true, inputVol: 1, master: 1, limiter: true, monitorAll: false,
      browserNS: true, echoCancel: false, autoGain: false,
    };
    this.devices = { input: 'default', output: 'default', monitor: 'default' };
    this.latency = 'low';
    this.stream = null;
    this.buffers = new Map();
    this.playing = [];
    this.previewing = false;
    this.gateOpen = false;
    this.peakHold = { in: 0, out: 0 };
    this.clipAt = { in: 0, out: 0 };
    this.getBlob = async () => null; // set by the app to load imported sound files
  }

  emit(type, detail) { this.dispatchEvent(new CustomEvent(type, { detail })); }

  async init(latency = this.latency) {
    this.latency = latency;
    if (this.ctx) await this.teardown();
    // latency is a preset name or a custom buffer size in milliseconds
    const hint = typeof latency === 'number' ? Math.min(0.5, Math.max(0.003, latency / 1000)) : LATENCY[latency] || 'interactive';
    const ctx = new AudioContext({ latencyHint: hint });
    this.ctx = ctx;
    await ctx.audioWorklet.addModule('worklet.js');
    this.build();
    this.applyVoice(this.voice, true);
    this.applyOpts();
    await this.applySinks();
    ctx.onstatechange = () => this.emit('state');
    if (this._restartMic) { this._restartMic = false; await this.startMic(); }
    this.emit('ready');
  }

  async teardown() {
    const hadMic = !!this.stream;
    this.stopAll();
    this.stopMic(true);
    try { await this.ctx.close(); } catch {}
    this.ctx = null;
    this.buffers.clear();
    this._restartMic = hadMic;
  }

  async resume() { if (this.ctx && this.ctx.state === 'suspended') await this.ctx.resume(); }

  build() {
    const c = this.ctx;
    const g = (v = 1) => { const n = c.createGain(); n.gain.value = v; return n; };
    this.inputGain = g();
    this.core = new AudioWorkletNode(c, 'vox-core', {
      numberOfInputs: 1, numberOfOutputs: 1, outputChannelCount: [2], channelCount: 1, channelCountMode: 'explicit',
    });
    this.core.port.onmessage = (e) => {
      if (e.data.open !== this.gateOpen) { this.gateOpen = e.data.open; this.emit('gate', this.gateOpen); }
    };
    this.inputGain.connect(this.core);
    const split = c.createChannelSplitter(2);
    this.core.connect(split);
    this.chainIn = g();
    this.chainOut = g();
    split.connect(this.chainIn, 0);
    this.wet = g();
    this.dry = g(0);
    split.connect(this.dry, 1);
    this.mods = this.makeModules();
    this.connectChain();
    this.chainOut.connect(this.wet);
    this.vol = g();
    this.wet.connect(this.vol);
    this.dry.connect(this.vol);
    this.pan = c.createStereoPanner();
    this.vol.connect(this.pan);
    this.talk = g();
    this.pan.connect(this.talk);
    this.voiceOut = g();
    this.talk.connect(this.voiceOut);

    this.routedBus = g();
    this.monitorBus = g();
    this.routeVoice = g();
    this.monitorVoice = g(0);
    this.voiceOut.connect(this.routeVoice).connect(this.routedBus);
    this.voiceOut.connect(this.monitorVoice).connect(this.monitorBus);

    this.boardMaster = g(this.opts.boardVol);
    this.routeBoard = g();
    this.boardMon = g();
    this.boardMaster.connect(this.routeBoard).connect(this.routedBus);
    this.boardMaster.connect(this.boardMon).connect(this.monitorBus);
    this.previewBus = g();
    this.previewBus.connect(this.monitorBus);

    const an = () => { const a = c.createAnalyser(); a.fftSize = 2048; a.smoothingTimeConstant = 0.75; return a; };
    this.anIn = an();
    this.anOut = an();
    this.anRouted = an();
    // safety limiters so loud voices or stacked sounds never hard-clip the output
    const limiter = () => { const l = c.createDynamicsCompressor(); l.threshold.value = -3; l.knee.value = 0; l.ratio.value = 20; l.attack.value = 0.001; l.release.value = 0.08; return l; };
    this.routedLimit = limiter();
    this.monitorLimit = limiter();
    this.routedBus.connect(this.routedLimit);
    this.monitorBus.connect(this.monitorLimit);
    this.inputGain.connect(this.anIn);
    this.voiceOut.connect(this.anOut);
    this.routedLimit.connect(this.anRouted);
    this.routedLimit.connect(c.destination);
    // "hear everything I send": a copy of the final output for your headphones
    this.monitorAllGain = g(0);
    this.routedLimit.connect(this.monitorAllGain).connect(this.monitorLimit);

    this.monitorDest = c.createMediaStreamDestination();
    this.monitorEl = new Audio();
    this.monitorEl.autoplay = true;
    this.monitorEl.srcObject = this.monitorDest.stream;
    this.monitorConn = null;
    this.bufTd = new Float32Array(2048);
  }

  makeModules() {
    const c = this.ctx;
    const g = (v = 1) => { const n = c.createGain(); n.gain.value = v; return n; };
    const bq = (type, freq, q = 0.707, gain = 0) => {
      const f = c.createBiquadFilter(); f.type = type; f.frequency.value = freq; f.Q.value = q; f.gain.value = gain; return f;
    };
    const lfo = (rate, depth, target) => {
      const o = c.createOscillator(); o.frequency.value = rate; const d = g(depth); o.connect(d).connect(target); o.start(); return d;
    };
    const wetDry = () => { const i = g(), o = g(), dry = g(1), wet = g(0); i.connect(dry).connect(o); wet.connect(o); return { i, o, dry, wet }; };
    const m = {};

    { // tone filter: steep high-pass + low-pass (telephone, radio, megaphone, underwater)
      const i = g(), hp1 = bq('highpass', 10), hp2 = bq('highpass', 10), lp1 = bq('lowpass', 22000), lp2 = bq('lowpass', 22000);
      i.connect(hp1).connect(hp2).connect(lp1).connect(lp2);
      m.filter = { in: i, out: lp2, nodes: { hp1, hp2, lp1, lp2 } };
    }
    { // equalizer: bass shelf, 5 bands, treble shelf, clarity (presence)
      const i = g(), low = bq('lowshelf', 200), high = bq('highshelf', 4000), pres = bq('peaking', 3200, 0.9);
      const bands = EQ_BANDS.map((f) => bq('peaking', f, 1.1));
      let last = i.connect(low);
      for (const b of bands) last = last.connect(b);
      last.connect(high).connect(pres);
      m.eq = { in: i, out: pres, nodes: { low, high, pres, bands } };
    }
    { // formant: moves vocal resonances up or down and tilts the spectrum
      const i = g(), peaks = [500, 1500, 2500].map((f) => bq('peaking', f, 2.2)), tiltLo = bq('lowshelf', 350), tiltHi = bq('highshelf', 2200);
      let last = i;
      for (const p of peaks) last = last.connect(p);
      last.connect(tiltLo).connect(tiltHi);
      m.formant = { in: i, out: tiltHi, nodes: { peaks, tiltLo, tiltHi } };
    }
    { // distortion
      const w = wetDry(), pre = g(1), shaper = c.createWaveShaper(), tone = bq('lowpass', 6500), post = g(1);
      shaper.oversample = '4x';
      w.i.connect(pre).connect(shaper).connect(tone).connect(post).connect(w.wet);
      m.distortion = { in: w.i, out: w.o, nodes: { ...w, pre, shaper, post } };
    }
    { // chorus: two modulated delay voices
      const w = wetDry(), d1 = c.createDelay(0.1), d2 = c.createDelay(0.1);
      d1.delayTime.value = 0.024; d2.delayTime.value = 0.017;
      lfo(1.1, 0.004, d1.delayTime); lfo(0.73, 0.003, d2.delayTime);
      const p1 = c.createStereoPanner(), p2 = c.createStereoPanner(); p1.pan.value = -0.5; p2.pan.value = 0.5;
      w.i.connect(d1).connect(p1).connect(w.wet); w.i.connect(d2).connect(p2).connect(w.wet);
      m.chorus = { in: w.i, out: w.o, nodes: w };
    }
    { // flanger: short modulated delay with feedback
      const w = wetDry(), d = c.createDelay(0.05), fb = g(0.6);
      d.delayTime.value = 0.0055; lfo(0.25, 0.0025, d.delayTime);
      w.i.connect(d); d.connect(fb).connect(d); d.connect(w.wet);
      m.flanger = { in: w.i, out: w.o, nodes: w };
    }
    { // echo / delay with a darkening feedback loop
      const w = wetDry(), d = c.createDelay(2), fb = g(0.35), lp = bq('lowpass', 3800);
      d.delayTime.value = 0.25;
      w.i.connect(d); d.connect(lp).connect(fb).connect(d); d.connect(w.wet);
      m.echo = { in: w.i, out: w.o, nodes: { ...w, d, fb } };
    }
    { // reverb: convolution with a generated room
      const w = wetDry(), conv = c.createConvolver();
      w.i.connect(conv).connect(w.wet);
      m.reverb = { in: w.i, out: w.o, nodes: { ...w, conv }, size: 0 };
    }
    { // compressor with make-up gain
      const i = g(), comp = c.createDynamicsCompressor(), make = g(1);
      comp.knee.value = 10; comp.attack.value = 0.003; comp.release.value = 0.2;
      i.connect(comp).connect(make);
      m.compressor = { in: i, out: make, nodes: { comp, make } };
    }
    return m;
  }

  connectChain() {
    this.chainIn.disconnect();
    for (const k of DEFAULT_ORDER) this.mods[k].out.disconnect();
    let last = this.chainIn;
    for (const k of this.voice.order) { last.connect(this.mods[k].in); last = this.mods[k].out; }
    last.connect(this.chainOut);
  }

  makeIR(seconds) {
    const c = this.ctx, rate = c.sampleRate, len = Math.max(1, Math.floor(rate * seconds)), pre = Math.floor(rate * 0.012);
    const ir = c.createBuffer(2, len + pre, rate);
    for (let ch = 0; ch < 2; ch++) {
      const d = ir.getChannelData(ch);
      for (let i = 0; i < len; i++) {
        const t = i / rate;
        d[i + pre] = (Math.random() * 2 - 1) * Math.exp((-6.9 * t) / seconds) * (i < rate * 0.004 ? i / (rate * 0.004) : 1);
      }
    }
    return ir;
  }

  // Apply a full set of voice parameters. Changes glide over ~40 ms so switching presets never clicks.
  applyVoice(v, instant = false) {
    const prevOrder = this.voice.order.join();
    this.voice = cloneVoice(v);
    v = this.voice;
    if (!this.ctx) return;
    const c = this.ctx, t = c.currentTime, tc = instant ? 0.001 : 0.04;
    const set = (param, val) => param.setTargetAtTime(val, t, tc);
    this.core.port.postMessage({ pitch: Math.pow(2, v.pitch / 12), ring: v.ring, ringFreq: v.ringFreq, whisper: v.whisper, crush: v.crush });

    const f = this.mods.filter.nodes;
    const lo = v.lowCut <= 25 ? 10 : v.lowCut, hi = v.highCut >= 19000 ? 22000 : v.highCut;
    set(f.hp1.frequency, lo); set(f.hp2.frequency, lo); set(f.lp1.frequency, hi); set(f.lp2.frequency, hi);

    const e = this.mods.eq.nodes;
    set(e.low.gain, v.bass); set(e.high.gain, v.treble); set(e.pres.gain, v.clarity * 9);
    e.bands.forEach((b, i) => set(b.gain, v.eq[i] || 0));

    const fm = this.mods.formant.nodes, ratio = Math.pow(2, v.formant / 12), fg = clamp(Math.abs(v.formant) * 0.8, 0, 9);
    [500, 1500, 2500].forEach((base, i) => { set(fm.peaks[i].frequency, base * ratio); set(fm.peaks[i].gain, fg); });
    set(fm.tiltLo.gain, -Math.sign(v.formant) * fg * 0.7); set(fm.tiltHi.gain, Math.sign(v.formant) * fg * 0.7);

    const di = this.mods.distortion.nodes, amt = v.distortion;
    if (this._distAmt !== amt) {
      this._distAmt = amt;
      const k = amt * 120, n = 2048, curve = new Float32Array(n);
      for (let i = 0; i < n; i++) { const x = (i * 2) / n - 1; curve[i] = ((1 + k) * x) / (1 + k * Math.abs(x)); }
      di.shaper.curve = curve;
    }
    set(di.wet.gain, amt > 0 ? Math.min(1, 0.25 + amt) / (1 + amt * 1.5) : 0); set(di.dry.gain, 1 - Math.min(0.9, amt * 1.2));

    const wetMix = (mod, x, dryLoss = 0.5) => { set(mod.nodes.wet.gain, x); set(mod.nodes.dry.gain, 1 - x * dryLoss); };
    wetMix(this.mods.chorus, v.chorus * 0.9, 0.3);
    wetMix(this.mods.flanger, v.flanger * 0.8, 0.3);
    wetMix(this.mods.echo, v.echo * 0.8, 0.15);
    set(this.mods.echo.nodes.d.delayTime, clamp(v.delay, 0.02, 1.5));
    set(this.mods.echo.nodes.fb.gain, clamp(v.feedback, 0, 0.9));
    wetMix(this.mods.reverb, v.reverb * 1.1, 0.45);
    if (v.reverb > 0 && Math.abs(this.mods.reverb.size - v.reverbSize) > 0.05) {
      this.mods.reverb.size = v.reverbSize;
      this.mods.reverb.nodes.conv.buffer = this.makeIR(clamp(v.reverbSize, 0.3, 8));
    }

    const cp = this.mods.compressor.nodes, thrDb = -6 - v.compression * 36, ratioC = 1 + v.compression * 11;
    set(cp.comp.threshold, thrDb); set(cp.comp.ratio, ratioC);
    set(cp.make.gain, Math.pow(10, (-thrDb * (1 - 1 / ratioC) * 0.45) / 20));

    set(this.vol.gain, clamp(v.volume, 0, 2));
    set(this.pan.pan, clamp(v.balance, -1, 1));
    if (v.order.join() !== prevOrder || instant) this.connectChain();
  }

  setOpts(patch) { Object.assign(this.opts, patch); this.applyOpts(); }

  applyOpts() {
    if (!this.ctx) return;
    const o = this.opts, t = this.ctx.currentTime, set = (p, v) => p.setTargetAtTime(v, t, 0.02);
    const wetAmt = o.changerOn ? o.intensity : 0;
    set(this.wet.gain, wetAmt);
    set(this.dry.gain, 1 - wetAmt);
    set(this.inputGain.gain, o.inputVol);
    const open = !o.muted && (o.mode !== 'ptt' || o.pttHeld);
    if (!this.previewing) {
      set(this.talk.gain, open ? 1 : 0);
      set(this.monitorVoice.gain, o.monitor && !o.monitorAll ? o.monitorVol : 0);
    }
    const all = o.monitorAll && !this.sameDevice();
    set(this.monitorAllGain.gain, all ? o.monitorVol : 0);
    set(this.routedBus.gain, o.master);
    for (const l of [this.routedLimit, this.monitorLimit]) { set(l.threshold, o.limiter ? -3 : 0); set(l.ratio, o.limiter ? 20 : 1); }
    set(this.boardMaster.gain, o.boardVol);
    set(this.boardMon.gain, o.boardMonitor && !all && !this.sameDevice() ? 1 : 0);
    let gateDb = -120, hold = 0.15;
    if (o.noiseReduction) gateDb = -52;
    if (o.mode === 'vad') { gateDb = Math.max(gateDb, o.vadDb); hold = 0.45; }
    this.core.port.postMessage({ gateDb, hold });
  }

  sameDevice() { return (this.devices.monitor || 'default') === (this.devices.output || 'default'); }

  async applySinks() {
    if (!this.ctx) return;
    const id = (x) => (x && x !== 'default' ? x : '');
    const warn = [];
    try { if (this.ctx.setSinkId) await this.ctx.setSinkId(id(this.devices.output)); }
    catch (err) { warn.push('Output device unavailable, using the default output.'); this.devices.output = 'default'; try { await this.ctx.setSinkId(''); } catch {} }
    if (this.monitorConn) { this.monitorLimit.disconnect(); this.monitorConn = null; }
    if (this.sameDevice()) {
      this.monitorLimit.connect(this.ctx.destination);
      this.monitorConn = 'dest';
      this.monitorEl.pause();
    } else {
      this.monitorLimit.connect(this.monitorDest);
      this.monitorConn = 'el';
      try { await this.monitorEl.setSinkId(id(this.devices.monitor)); }
      catch { warn.push('Headphones device unavailable, using the default output.'); this.devices.monitor = 'default'; }
      this.monitorEl.play().catch(() => {});
    }
    this.applyOpts();
    if (warn.length) this.emit('warning', warn.join(' '));
  }

  async setDevices(patch) {
    const micChanged = patch.input && patch.input !== this.devices.input;
    Object.assign(this.devices, patch);
    await this.applySinks();
    if (micChanged && this.stream) await this.startMic();
  }

  // ---------- microphone ----------
  async startMic() {
    if (!this.ctx) await this.init();
    await this.resume();
    this.stopMic(true);
    const o = this.opts;
    const audio = { echoCancellation: o.echoCancel, noiseSuppression: o.browserNS, autoGainControl: o.autoGain, channelCount: 1 };
    if (this.devices.input && this.devices.input !== 'default') audio.deviceId = { exact: this.devices.input };
    let stream;
    try {
      stream = await navigator.mediaDevices.getUserMedia({ audio });
    } catch (err) {
      if (audio.deviceId && (err.name === 'OverconstrainedError' || err.name === 'NotFoundError')) {
        delete audio.deviceId;
        this.devices.input = 'default';
        stream = await navigator.mediaDevices.getUserMedia({ audio });
        this.emit('warning', 'The selected microphone was not found, so VoxLab switched to the default microphone.');
      } else throw err;
    }
    this.stream = stream;
    this.micSrc = this.ctx.createMediaStreamSource(stream);
    this.micSrc.connect(this.inputGain);
    const track = stream.getAudioTracks()[0];
    track.onended = () => { if (this.stream === stream) { this.stopMic(); this.emit('micLost'); } };
    this.emit('mic', true);
  }

  stopMic(silent = false) {
    if (this.micSrc) { try { this.micSrc.disconnect(); } catch {} this.micSrc = null; }
    if (this.stream) { this.stream.getTracks().forEach((t) => t.stop()); this.stream = null; }
    if (!silent) this.emit('mic', false);
  }

  get micOn() { return !!this.stream; }

  // ---------- meters ----------
  level(an, key) {
    an.getFloatTimeDomainData(this.bufTd);
    let peak = 0, sum = 0;
    for (let i = 0; i < this.bufTd.length; i++) { const a = Math.abs(this.bufTd[i]); if (a > peak) peak = a; sum += a * a; }
    const now = performance.now();
    if (peak >= 0.99) this.clipAt[key] = now;
    return { peak: toDb(peak), rms: toDb(Math.sqrt(sum / this.bufTd.length)), clip: now - this.clipAt[key] < 1200 };
  }

  levels() {
    if (!this.ctx) return null;
    return { in: this.level(this.anIn, 'in'), out: this.level(this.anRouted, 'out') };
  }

  latencyMs() {
    if (!this.ctx) return null;
    return Math.round(((this.ctx.baseLatency || 0) + (this.ctx.outputLatency || 0)) * 1000 + 45 * (Math.abs(this.voice.pitch) > 0.01 ? 1 : 0));
  }

  // ---------- voice previews with a recorded test line ----------
  async recordTestClip(seconds = 4) {
    if (!this.stream) await this.startMic();
    const dest = this.ctx.createMediaStreamDestination();
    this.inputGain.connect(dest);
    const rec = new MediaRecorder(dest.stream);
    const chunks = [];
    rec.ondataavailable = (e) => chunks.push(e.data);
    const done = new Promise((r) => (rec.onstop = r));
    rec.start();
    await new Promise((r) => setTimeout(r, seconds * 1000));
    rec.stop();
    await done;
    this.inputGain.disconnect(dest);
    const blob = new Blob(chunks, { type: rec.mimeType });
    this.testClip = await this.ctx.decodeAudioData(await blob.arrayBuffer());
    return this.testClip;
  }

  async previewVoice(voice) {
    if (!this.testClip || this.previewing) return false;
    await this.resume();
    const saved = cloneVoice(this.voice), savedChanger = this.opts.changerOn;
    this.previewing = true;
    const t = this.ctx.currentTime;
    this.routeVoice.gain.setTargetAtTime(0, t, 0.01);
    this.talk.gain.setTargetAtTime(1, t, 0.01);
    this.monitorVoice.gain.setTargetAtTime(1, t, 0.01);
    if (this.micSrc) this.micSrc.disconnect();
    this.opts.changerOn = true;
    this.applyOpts();
    this.applyVoice(voice, true);
    const src = this.ctx.createBufferSource();
    src.buffer = this.testClip;
    src.connect(this.inputGain);
    src.start();
    this.emit('preview', true);
    await new Promise((r) => (src.onended = r));
    await new Promise((r) => setTimeout(r, 900));
    src.disconnect();
    this.applyVoice(saved, true);
    this.opts.changerOn = savedChanger;
    if (this.micSrc) this.micSrc.connect(this.inputGain);
    this.routeVoice.gain.setTargetAtTime(1, this.ctx.currentTime, 0.01);
    this.previewing = false;
    this.applyOpts();
    this.emit('preview', false);
    return true;
  }

  // ---------- soundboard ----------
  async bufferFor(sound) {
    const key = sound.source.type === 'synth' ? 'synth:' + sound.source.key : 'file:' + sound.source.blobId;
    if (this.buffers.has(key)) return this.buffers.get(key);
    let buf;
    if (sound.source.type === 'synth') buf = await renderSound(sound.source.key, this.ctx.sampleRate);
    else {
      const blob = await this.getBlob(sound.source.blobId);
      if (!blob) throw new Error('The audio file for "' + sound.name + '" is missing.');
      buf = await this.ctx.decodeAudioData(await blob.arrayBuffer());
    }
    this.buffers.set(key, buf);
    return buf;
  }

  forget(sound) {
    const key = sound.source.type === 'synth' ? 'synth:' + sound.source.key : 'file:' + sound.source.blobId;
    this.buffers.delete(key);
  }

  async play(sound, { preview = false, offset = null, mode = null } = {}) {
    if (!this.ctx) await this.init();
    await this.resume();
    const m = mode || sound.mode || 'overlap';
    if (m === 'restart') this.stop(sound.id);
    if (m === 'stopOthers') this.stopAll();
    const buf = await this.bufferFor(sound);
    const start = clamp(sound.trimStart || 0, 0, buf.duration);
    const end = sound.trimEnd ? clamp(sound.trimEnd, start + 0.01, buf.duration) : buf.duration;
    const from = offset != null ? offset : start;
    const src = this.ctx.createBufferSource();
    src.buffer = buf;
    const gain = this.ctx.createGain();
    gain.gain.value = sound.volume ?? 1;
    src.connect(gain).connect(preview ? this.previewBus : this.boardMaster);
    const when = this.ctx.currentTime + (offset == null ? (sound.delay || 0) / 1000 : 0);
    if (sound.loop) { src.loop = true; src.loopStart = start; src.loopEnd = end; src.start(when, from); }
    else src.start(when, from, Math.max(0.01, end - from));
    const inst = { id: sound.id, sound, src, gain, when, from, start, end, preview, paused: false };
    this.playing.push(inst);
    src.onended = () => {
      if (inst.paused) return;
      this.playing = this.playing.filter((x) => x !== inst);
      this.emit('playing');
    };
    this.emit('playing');
    return inst;
  }

  position(inst) {
    if (inst.paused) return inst.pausedAt;
    const el = Math.max(0, this.ctx.currentTime - inst.when);
    if (inst.sound.loop) { const len = inst.end - inst.start; return inst.start + ((inst.from - inst.start + el) % len); }
    return Math.min(inst.end, inst.from + el);
  }

  progress(id) {
    const inst = this.playing.find((x) => x.id === id && !x.preview);
    if (!inst || !this.ctx) return null;
    return { p: (this.position(inst) - inst.start) / (inst.end - inst.start), paused: inst.paused };
  }

  isPlaying(id) { return this.playing.some((x) => x.id === id); }

  pause(id) {
    for (const inst of this.playing) {
      if (inst.id !== id || inst.paused) continue;
      inst.pausedAt = this.position(inst);
      inst.paused = true;
      try { inst.src.stop(); } catch {}
    }
    this.emit('playing');
  }

  async resumeSound(id) {
    const paused = this.playing.filter((x) => x.id === id && x.paused);
    this.playing = this.playing.filter((x) => !(x.id === id && x.paused));
    for (const inst of paused) await this.play(inst.sound, { preview: inst.preview, offset: inst.pausedAt, mode: 'overlap' });
    this.emit('playing');
  }

  stop(id) {
    for (const inst of this.playing.filter((x) => x.id === id)) { inst.paused = true; try { inst.src.stop(); } catch {} }
    this.playing = this.playing.filter((x) => x.id !== id);
    this.emit('playing');
  }

  stopAll() {
    for (const inst of this.playing) { inst.paused = true; try { inst.src.stop(); } catch {} }
    this.playing = [];
    if (this.seqToken) this.seqToken.cancelled = true;
    this.emit('playing');
  }

  async playSequence(steps, lookup) {
    if (this.seqToken) this.seqToken.cancelled = true;
    const token = (this.seqToken = { cancelled: false });
    for (const step of steps) {
      if (token.cancelled) return;
      const sound = lookup(step.sound);
      if (!sound) continue;
      const inst = await this.play({ ...sound, loop: false }, { mode: 'overlap' });
      const len = (inst.end - inst.start) * 1000 + (sound.delay || 0);
      await new Promise((r) => setTimeout(r, len + (step.gap || 0)));
    }
  }

  async testTone(where) {
    if (!this.ctx) await this.init();
    await this.resume();
    const c = this.ctx, o = c.createOscillator(), g = c.createGain(), t = c.currentTime;
    o.frequency.value = 660;
    g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(0.25, t + 0.02); g.gain.setValueAtTime(0.25, t + 0.6); g.gain.linearRampToValueAtTime(0, t + 0.7);
    o.connect(g).connect(where === 'monitor' ? this.monitorBus : this.routedBus);
    o.start(t); o.stop(t + 0.75);
  }

  // ---------- recorder ----------
  recSources() { return { mic: this.inputGain, voice: this.voiceOut, board: this.boardMaster, mix: this.routedBus }; }

  startRecording(source, bitrate) {
    const node = this.recSources()[source];
    this.recDest = this.ctx.createMediaStreamDestination();
    node.connect(this.recDest);
    this.recNode = node;
    const mime = MediaRecorder.isTypeSupported('audio/webm;codecs=opus') ? 'audio/webm;codecs=opus' : '';
    this.rec = new MediaRecorder(this.recDest.stream, { mimeType: mime || undefined, audioBitsPerSecond: bitrate });
    this.recChunks = [];
    this.rec.ondataavailable = (e) => { if (e.data.size) this.recChunks.push(e.data); };
    this.rec.start(500);
    this.emit('rec', 'recording');
  }

  pauseRecording() { if (this.rec && this.rec.state === 'recording') { this.rec.pause(); this.emit('rec', 'paused'); } }
  resumeRecording() { if (this.rec && this.rec.state === 'paused') { this.rec.resume(); this.emit('rec', 'recording'); } }

  stopRecording() {
    return new Promise((resolve) => {
      if (!this.rec) return resolve(null);
      const rec = this.rec;
      rec.onstop = () => {
        try { this.recNode.disconnect(this.recDest); } catch {}
        this.rec = null;
        this.emit('rec', 'idle');
        resolve(new Blob(this.recChunks, { type: rec.mimeType || 'audio/webm' }));
      };
      rec.stop();
    });
  }

  get recState() { return this.rec ? this.rec.state : 'idle'; }

  async decode(blob) {
    if (!this.ctx) await this.init();
    return this.ctx.decodeAudioData(await blob.arrayBuffer());
  }
}

// Encode part of an AudioBuffer as a 16-bit WAV file.
export function encodeWav(buf, start = 0, end = buf.duration) {
  const rate = buf.sampleRate, ch = Math.min(2, buf.numberOfChannels);
  const s0 = Math.floor(start * rate), s1 = Math.floor(end * rate), n = Math.max(0, s1 - s0);
  const data = new DataView(new ArrayBuffer(44 + n * ch * 2));
  const str = (o, s) => { for (let i = 0; i < s.length; i++) data.setUint8(o + i, s.charCodeAt(i)); };
  str(0, 'RIFF'); data.setUint32(4, 36 + n * ch * 2, true); str(8, 'WAVE'); str(12, 'fmt ');
  data.setUint32(16, 16, true); data.setUint16(20, 1, true); data.setUint16(22, ch, true); data.setUint32(24, rate, true);
  data.setUint32(28, rate * ch * 2, true); data.setUint16(32, ch * 2, true); data.setUint16(34, 16, true); str(36, 'data');
  data.setUint32(40, n * ch * 2, true);
  const chans = [...Array(ch)].map((_, i) => buf.getChannelData(i));
  let o = 44;
  for (let i = s0; i < s1; i++) for (let c = 0; c < ch; c++) { const v = clamp(chans[c][i], -1, 1); data.setInt16(o, v < 0 ? v * 0x8000 : v * 0x7fff, true); o += 2; }
  return new Blob([data], { type: 'audio/wav' });
}
