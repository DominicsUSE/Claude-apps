// VoxLab core voice processor (runs on the real-time audio thread).
// Output channel 0: processed voice (gate, pitch shift, ring mod, whisper, bit crush).
// Output channel 1: the same input after the gate only, used as the "dry" voice.
//
// Real-time rules followed here: no allocation inside process(), no locks, no UI work,
// messages only when something changes, and every parameter glides to its new value so
// switching presets mid-sentence does not click.
const TWO_PI = 6.283185307179586;
// sin^2 crossfade window for the pitch shifter, precomputed once (was two Math.sin per sample)
const WIN_N = 4096;
const WIN = new Float32Array(WIN_N + 1);
for (let i = 0; i <= WIN_N; i++) { const s = Math.sin((Math.PI * i) / WIN_N); WIN[i] = s * s; }

class VoxCore extends AudioWorkletProcessor {
  constructor(options) {
    super();
    const o = (options && options.processorOptions) || {};
    // targets (t) set by messages; current values (c) glide toward them per sample
    this.t = { pitch: 1, ring: 0, whisper: 0, crush: 0 };
    this.c = { ring: 0, whisper: 0, crush: 0 };
    this.ringFreq = 40;
    this.gateDb = -120;
    this.hold = 0.15;
    this.size = 1 << 15;
    this.mask = this.size - 1;
    this.buf = new Float32Array(this.size);
    this.w = 0;
    this.setWindow(o.windowMs || 35);
    this.phase = 0;
    this.pitch = 1;
    this.env = 0;
    this.gain = 1;
    this.holdLeft = 0;
    this.ringPh = 0;
    this.crushCount = 0;
    this.crushHeld = 0;
    this.open = false;
    this.sinceMsg = 0;
    this.glide = 1 - Math.exp(-1 / (sampleRate * 0.03)); // ~30 ms parameter smoothing
    // loopback capture: preallocated, filled only when requested
    this.cap = new Float32Array(Math.ceil(sampleRate * 1.5));
    this.capPos = -1;
    this.capStart = 0;
    this.port.onmessage = (e) => this.onMsg(e.data);
  }

  setWindow(ms) {
    this.win = Math.max(64, Math.min(this.size / 2, Math.round((sampleRate * ms) / 1000)));
  }

  onMsg(d) {
    if (d.pitch !== undefined) this.t.pitch = d.pitch;
    if (d.ring !== undefined) this.t.ring = d.ring;
    if (d.whisper !== undefined) this.t.whisper = d.whisper;
    if (d.crush !== undefined) this.t.crush = d.crush;
    if (d.ringFreq !== undefined) this.ringFreq = d.ringFreq;
    if (d.gateDb !== undefined) this.gateDb = d.gateDb;
    if (d.hold !== undefined) this.hold = d.hold;
    if (d.windowMs !== undefined) this.setWindow(d.windowMs);
    if (d.capture) { this.capPos = 0; this.capStart = currentFrame; }
  }

  process(inputs, outputs) {
    const out = outputs[0];
    const wet = out[0];
    const dry = out[1];
    if (!wet) return true;
    const inp = inputs[0] && inputs[0][0];
    const n = wet.length;
    const t = this.t, c = this.c, buf = this.buf, mask = this.mask, W = this.win, g = this.glide;
    const att = 0.9895, rel = 0.99965; // ~2 ms attack, ~60 ms release at 48 kHz
    const gateOn = this.gateDb > -119;
    const thr = gateOn ? Math.pow(10, this.gateDb / 20) : 0;
    const holdS = this.hold * sampleRate;
    // pitch ratio glides per block (128 frames) so a preset change never jumps
    this.pitch += (t.pitch - this.pitch) * 0.25;
    if (Math.abs(this.pitch - t.pitch) < 1e-4) this.pitch = t.pitch;
    const shifting = Math.abs(this.pitch - 1) > 0.001;
    const dphase = (1 - this.pitch) / W;
    const ringInc = (TWO_PI * this.ringFreq) / sampleRate;
    const fxRing = t.ring > 0 || c.ring > 1e-4, fxWhisper = t.whisper > 0 || c.whisper > 1e-4, fxCrush = t.crush > 0 || c.crush > 1e-4;

    if (this.capPos >= 0 && inp) {
      const room = this.cap.length - this.capPos, k = n < room ? n : room;
      for (let i = 0; i < k; i++) this.cap[this.capPos + i] = inp[i];
      this.capPos += k;
      if (this.capPos >= this.cap.length) { this.port.postMessage({ captured: this.cap, start: this.capStart }); this.capPos = -1; }
    }

    for (let i = 0; i < n; i++) {
      let x = inp ? inp[i] : 0;

      if (gateOn) {
        const a = x < 0 ? -x : x;
        this.env = a > this.env ? att * this.env + (1 - att) * a : rel * this.env + (1 - rel) * a;
        if (this.env > thr) this.holdLeft = holdS;
        else if (this.holdLeft > 0) this.holdLeft--;
        const target = this.holdLeft > 0 ? 1 : 0;
        this.gain += (target - this.gain) * (target > this.gain ? 0.02 : 0.0012);
        x *= this.gain;
      } else {
        this.gain = 1;
        this.holdLeft = 1;
      }
      if (dry) dry[i] = x;

      buf[this.w] = x;
      if (shifting) {
        this.phase += dphase;
        this.phase -= Math.floor(this.phase);
        let y = 0;
        for (let h = 0; h < 2; h++) {
          let ph = this.phase + h * 0.5;
          if (ph >= 1) ph -= 1;
          const r = this.w - (ph * W + 1);
          const ri = Math.floor(r);
          const fr = r - ri;
          const s0 = buf[ri & mask];
          const s1 = buf[(ri + 1) & mask];
          y += (s0 + (s1 - s0) * fr) * WIN[(ph * WIN_N) | 0];
        }
        x = y;
      }
      this.w = (this.w + 1) & mask;

      if (fxRing) {
        c.ring += (t.ring - c.ring) * g;
        this.ringPh += ringInc;
        if (this.ringPh > TWO_PI) this.ringPh -= TWO_PI;
        x = x * (1 - c.ring) + x * Math.sin(this.ringPh) * c.ring;
      }
      if (fxWhisper) {
        c.whisper += (t.whisper - c.whisper) * g;
        x = x * (1 - c.whisper) + x * (Math.random() * 2 - 1) * c.whisper * 1.8;
      }
      if (fxCrush) {
        c.crush += (t.crush - c.crush) * g;
        if (c.crush > 0.002) {
          if (this.crushCount <= 0) {
            const levels = Math.pow(2, Math.max(3, 16 - c.crush * 13)) / 2;
            this.crushHeld = Math.round(x * levels) / levels;
            this.crushCount = 1 + Math.floor(c.crush * 14);
          }
          this.crushCount--;
          x = this.crushHeld;
        }
      }
      wet[i] = x;
    }

    // tell the UI only when the gate opens or closes (at most ~20 times a second)
    this.sinceMsg += n;
    const open = this.holdLeft > 0;
    if (open !== this.open && this.sinceMsg >= 2048) {
      this.open = open;
      this.sinceMsg = 0;
      this.port.postMessage(open);
    }
    return true;
  }
}

registerProcessor('vox-core', VoxCore);

// Zero-lookahead compressor / limiter. Chromium's DynamicsCompressorNode delays audio by 6 ms
// (lookahead); VoxLab used two of them in the voice path. This one adds no delay: a fast peak
// envelope sets the gain, and in limiter mode a soft ceiling catches anything faster than the attack.
class VoxDyn extends AudioWorkletProcessor {
  constructor(options) {
    super();
    const p = (options && options.processorOptions) || {};
    this.on = p.on !== false; this.thr = p.thr ?? -3; this.ratio = p.ratio ?? 20; this.att = p.att ?? 0.0008;
    this.rel = p.rel ?? 0.08; this.makeup = p.makeup ?? 1; this.clip = !!p.clip; this.ceiling = p.ceiling ?? -0.5;
    this.env = 0;
    this.coef();
    this.port.onmessage = (e) => { Object.assign(this, e.data); this.coef(); };
  }
  coef() {
    this.a = Math.exp(-1 / (sampleRate * Math.max(0.0001, this.att)));
    this.r = Math.exp(-1 / (sampleRate * Math.max(0.001, this.rel)));
    this.thrLin = Math.pow(10, this.thr / 20);
    this.ceil = Math.pow(10, this.ceiling / 20);
    this.knee = this.ceil * 0.85;
    this.expo = 1 / Math.max(1, this.ratio) - 1;
  }
  process(inputs, outputs) {
    const inp = inputs[0], out = outputs[0];
    const n = out[0].length, chs = out.length;
    if (!inp || !inp.length) { for (let c = 0; c < chs; c++) out[c].fill(0); return true; }
    const a = this.a, r = this.r, thr = this.thrLin, expo = this.expo, mk = this.makeup, on = this.on, clip = this.clip && on;
    const knee = this.knee, span = this.ceil - this.knee;
    for (let i = 0; i < n; i++) {
      let peak = 0;
      for (let c = 0; c < inp.length; c++) { const v = inp[c][i]; const av = v < 0 ? -v : v; if (av > peak) peak = av; }
      this.env = peak > this.env ? a * this.env + (1 - a) * peak : r * this.env + (1 - r) * peak;
      const g = (on && this.env > thr ? Math.pow(this.env / thr, expo) : 1) * mk;
      for (let c = 0; c < chs; c++) {
        let x = (inp[c] || inp[0])[i] * g;
        if (clip) { const ax = x < 0 ? -x : x; if (ax > knee) { const y = knee + span * Math.tanh((ax - knee) / span); x = x < 0 ? -y : y; } }
        out[c][i] = x;
      }
    }
    return true;
  }
}
registerProcessor('vox-dyn', VoxDyn);
