// Native low-latency engine (Windows WASAPI) as seen from the page. The audio itself never passes through
// here: voxlab-audio.exe captures, processes and plays the voice. This module only sends settings and
// shows what the engine reports (devices, levels, buffer sizes, dropouts, measured round trip).
const bridge = window.voxlab?.native;

const VOICE_KEYS = ['pitch', 'formant', 'bass', 'treble', 'clarity', 'lowCut', 'highCut', 'distortion', 'chorus', 'flanger', 'echo', 'delay', 'feedback',
  'reverb', 'reverbSize', 'compression', 'ring', 'ringFreq', 'whisper', 'crush', 'volume', 'balance'];
const OPT_KEYS = ['changerOn', 'intensity', 'muted', 'pttHeld', 'mode', 'vadDb', 'noiseReduction', 'inputVol', 'master', 'limiter', 'limitDb', 'limitRelease', 'pitchWindow'];
const fmt = (v) => (typeof v === 'boolean' ? (v ? '1' : '0') : typeof v === 'number' ? String(+v.toFixed(5)) : String(v));

export const native = {
  available: false,
  running: false,
  info: null,
  devices: { inputs: [], outputs: [] },
  levels: { in: -120, out: -120, clipIn: false, clipOut: false, gate: false },
  clipAt: { in: -1e9, out: -1e9 },
  stats: null,
  measured: null,
  sent: {},
  listeners: new Set(),

  async init() {
    if (!bridge) return false;
    try { this.available = await bridge.available(); } catch { this.available = false; }
    if (this.available) bridge.onEvent((e) => this.onEvent(e));
    return this.available;
  },

  on(fn) { this.listeners.add(fn); },

  onEvent(e) {
    switch (e.event) {
      case 'devices': this.devices = { inputs: e.inputs || [], outputs: e.outputs || [] }; break;
      case 'started': this.running = true; this.info = e; this.stats = null; break;
      case 'stopped': case 'lost': case 'exit': this.running = false; this.info = null; break;
      case 'levels':
        this.levels = e;
        if (e.clipIn) this.clipAt.in = performance.now();
        if (e.clipOut) this.clipAt.out = performance.now();
        break;
      case 'stats': this.stats = e; break;
      case 'measured': if (e.ok) this.measured = { ...e, at: Date.now() }; break;
    }
    for (const fn of this.listeners) fn(e);
  },

  wait(pred, ms) {
    return new Promise((resolve, reject) => {
      const fn = (e) => { if (pred(e)) { clearTimeout(t); this.listeners.delete(fn); resolve(e); } };
      const t = setTimeout(() => { this.listeners.delete(fn); reject(new Error('The native engine did not answer.')); }, ms);
      this.listeners.add(fn);
    });
  },

  async listDevices() {
    const p = this.wait((e) => e.event === 'devices' || e.event === 'error', 5000);
    await bridge.cmd('devices');
    const e = await p;
    if (e.event === 'error') throw new Error(e.message);
    return this.devices;
  },

  async start(input, output, mode, period, voice, opts) {
    this.sent = {};
    await this.sync(voice, opts);
    const p = this.wait((e) => e.event === 'started' || e.event === 'error', 10000);
    await bridge.cmd('start', [input || 'default', output || 'default', mode, period | 0]);
    const e = await p;
    if (e.event === 'error') throw new Error(e.message);
    return e;
  },

  async stop() {
    if (!this.running) return;
    this.running = false;
    await bridge.cmd('stop');
  },

  // Sends only the settings that changed since the last call.
  async sync(voice, opts) {
    if (!bridge) return;
    const want = {};
    for (const k of VOICE_KEYS) want[k] = fmt(voice[k]);
    want.eq = voice.eq.map((x) => fmt(x)).join(',');
    want.order = voice.order.join(',');
    for (const k of OPT_KEYS) if (opts[k] !== undefined) want[k] = fmt(opts[k]);
    const changed = {};
    for (const [k, v] of Object.entries(want)) if (this.sent[k] !== v) changed[k] = v;
    if (!Object.keys(changed).length) return;
    Object.assign(this.sent, changed);
    await bridge.cmd('set', [changed]);
  },

  async measure(runs = 5) {
    const p = this.wait((e) => e.event === 'measured' || e.event === 'error', 25000);
    await bridge.cmd('measure', [runs]);
    const e = await p;
    if (e.event === 'error') throw new Error(e.message);
    if (!e.ok) throw new Error(e.message);
    return e;
  },
};
