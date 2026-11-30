// VoxLab core voice processor (runs on the real-time audio thread).
// Output channel 0: processed voice (gate, pitch shift, ring mod, whisper, bit crush).
// Output channel 1: the same input after the gate only, used as the "dry" voice.
//
// Real-time rules followed here: no allocation inside process(), no locks, no UI work,
// messages only when something changes, and every parameter glides to its new value so
// switching presets mid-sentence does not click.
const TWO_PI = 6.283185307179586;
// sin^2 crossfade curve for the pitch shifter splices, precomputed once
const WIN_N = 4096;
const WIN = new Float32Array(WIN_N + 1);
for (let i = 0; i <= WIN_N; i++) { const s = Math.sin((Math.PI * i) / WIN_N); WIN[i] = s * s; }

// Low-latency pitch shifter (the same algorithm as Shifter in native/dsp.h).
// One read head moves through a short delay line at the pitch ratio. When the delay runs out (pitch up) or
// grows past about one pitch period (pitch down), the head jumps by a whole waveform period to the spot that
// matches best (energy-matched cross-correlation, as in WSOLA) and crossfades there. The delay stays near
// half a pitch period (about 2.5-6 ms for speech) instead of half of a fixed 25-50 ms window, and because
// splices land on matching waveform they do not warble. Allocation-free after construction.
class Shifter {
  constructor(sr) {
    this.size = 1 << 15; this.mask = this.size - 1; this.buf = new Float32Array(this.size);
    this.tmin = Math.round(sr * 0.002); // shortest jump: 2 ms (500 Hz voice)
    this.tmax = Math.round(sr * 0.015); // longest jump: 15 ms (67 Hz voice)
    this.cor = new Float32Array(this.tmax + 1);
    this.seg = new Float32Array(Math.ceil(sr * 0.005) + 16); // the reference segment, copied once per search
    this.period = Math.round(sr * 0.006); this.half = Math.round(sr * 0.0005);
    this.w = 0; this.rp = 0; this.op = 0; this.fade = 0; this.fl = 1; this.mix = 0; this.avg = 0; this.lastC = 0;
    this.ahead = Math.round(sr * 0.001); // pitch up: the fading-out head may run at most 1 ms ahead
    this.setXfade(sr, 2.5);
  }

  setXfade(sr, ms) { this.L = Math.max(16, Math.min(this.seg.length, Math.round((sr * ms) / 1000))); }

  read(pos) { const i = Math.floor(pos), f = pos - i, b = this.buf, m = this.mask, a = b[i & m]; return a + (b[(i + 1) & m] - a) * f; }

  // Best jump J in [lo, hi]: compares the L samples just before the read head (base) - audio that has already
  // been played - with the L samples J earlier (dir -1) or later (dir +1). Matching on the past means the head
  // never has to stay a crossfade ahead of the newest audio, so the crossfade adds no delay. first = true: the smallest J within 90 % of the best match, moved to the top of
  // its peak (one waveform period rather than two); first = false: the best match. Sets lastC.
  search(base, lo, hi, dir, first) {
    const b = this.buf, m = this.mask, L = this.L, cor = this.cor, A = this.seg, size = this.size;
    const ref = base - L;
    let ea = 0;
    for (let k = 0; k < L; k++) { const v = b[(ref + k) & m]; A[k] = v; ea += v * v; }
    if (ea < 1e-9 * L) { this.lastC = 1; return lo; } // silence: any jump is clean; take the shortest
    let st = ref + dir * lo, eb = 0, best = -2, bestJ = lo;
    for (let k = 0; k < L; k++) { const v = b[(st + k) & m]; eb += v * v; }
    for (let J = lo; J <= hi; J++) {
      let xy = 0;
      const s0 = st & m;
      if (s0 + L <= size) for (let k = 0; k < L; k++) xy += A[k] * b[s0 + k];
      else for (let k = 0; k < L; k++) xy += A[k] * b[(st + k) & m];
      const c = (2 * xy) / (ea + eb + 1e-12); // like normalised correlation, but a quieter or louder segment (e.g. the silence before a word) also scores low
      cor[J] = c;
      if (c > best) { best = c; bestJ = J; }
      if (dir < 0) { const v = b[(st - 1) & m], u = b[(st - 1 + L) & m]; eb += v * v - u * u; st--; }
      else { const v = b[st & m], u = b[(st + L) & m]; eb += u * u - v * v; st++; }
      if (eb < 0) eb = 0;
    }
    this.lastC = best;
    if (best < 0.1) return lo; // nothing matches (e.g. the start of a word): take the shortest jump
    if (!first) return bestJ;
    // first lag over the threshold, then up to the top of that peak (exact period, so the pitch stays exact)
    const thr = best * 0.9;
    for (let J = lo; J <= hi; J++) if (cor[J] >= thr) { while (J < hi && cor[J + 1] > cor[J]) J++; return J; }
    return bestJ;
  }

  // One sample in, one out. r = pitch ratio; on = shifting (off fades back to the direct signal).
  process(x, r, on) {
    this.buf[this.w & this.mask] = x;
    this.w++;
    if (!on && this.mix <= 0) { this.rp = this.w - 3; this.fade = 0; this.avg = 0; return x; }
    if (r > 2) r = 2; else if (r < 0.5) r = 0.5;
    const L = this.L;
    // Pitch up: during a crossfade the fading-out head runs ahead by fl*(r-1), so the crossfade is shortened at
    // large ratios to keep that under 1 ms. The smallest safe delay is that run-ahead plus 2 samples.
    const fl = r > 1 ? Math.max(16, Math.min(L, Math.floor(this.ahead / (r - 1)))) : L;
    const dmin = r > 1 ? Math.ceil(fl * (r - 1)) + 2 : 2;
    this.mix = on ? Math.min(1, this.mix + 1 / L) : Math.max(0, this.mix - 1 / L);
    let y = this.read(this.rp);
    if (this.fade > 0) {
      const g = WIN[(((this.fl - this.fade) / this.fl) * (WIN_N / 2)) | 0];
      y = y * g + this.read(this.op) * (1 - g);
      this.op += r;
      this.fade--;
    }
    this.rp += r;
    const d = this.w - 1 - this.rp; // current delay in samples
    if (x > 1e-3 || x < -1e-3) this.avg += (d - this.avg) * 0.0005; // average while there is voice, not over silent gaps
    if (this.fade === 0) {
      if (d < 1 || d > this.size / 2) this.rp = this.w - 1 - dmin; // never expected; keeps the head valid
      else if (r > 1.0005 && d < dmin) { // pitch up: delay ran out, jump back about one period
        const lo = Math.max(this.tmin, Math.ceil((fl + 1) * (r - 1)) + 1);
        const J = this.search(Math.floor(this.rp), lo, Math.max(lo, this.tmax), -1, true);
        this.op = this.rp; this.rp -= J; this.fade = this.fl = fl; this.period = J;
      } else if (r < 0.9995 && d > dmin + this.period + this.half) { // pitch down: delay grew by a period
        // measure the period on the audio just behind the head (full range), then skip forward by the best match
        // within half a millisecond of it
        const base = Math.floor(this.rp), room = Math.floor(d - dmin);
        const P = this.search(base, this.tmin, this.tmax, -1, true);
        this.period = P;
        if (room >= P + this.half || room >= this.tmax) {
          const J = this.search(base, Math.max(this.tmin, P - this.half), Math.min(room, P + this.half), 1, false);
          this.op = this.rp; this.rp += J; this.fade = this.fl = L;
        }
      }
    }
    return x * (1 - this.mix) + y * this.mix;
  }
}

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
    this.sh = new Shifter(sampleRate);
    this.sh.setXfade(sampleRate, o.xfadeMs || 2.5);
    this.pitch = 1;
    this.pitchMsSent = -1;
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

  onMsg(d) {
    if (d.pitch !== undefined) this.t.pitch = d.pitch;
    if (d.ring !== undefined) this.t.ring = d.ring;
    if (d.whisper !== undefined) this.t.whisper = d.whisper;
    if (d.crush !== undefined) this.t.crush = d.crush;
    if (d.ringFreq !== undefined) this.ringFreq = d.ringFreq;
    if (d.gateDb !== undefined) this.gateDb = d.gateDb;
    if (d.hold !== undefined) this.hold = d.hold;
    if (d.xfadeMs !== undefined) this.sh.setXfade(sampleRate, d.xfadeMs);
    if (d.capture) { this.capPos = 0; this.capStart = currentFrame; }
  }

  process(inputs, outputs) {
    const out = outputs[0];
    const wet = out[0];
    const dry = out[1];
    if (!wet) return true;
    const inp = inputs[0] && inputs[0][0];
    const n = wet.length;
    const t = this.t, c = this.c, g = this.glide, sh = this.sh;
    const att = 0.9895, rel = 0.99965; // ~2 ms attack, ~60 ms release at 48 kHz
    const gateOn = this.gateDb > -119;
    const thr = gateOn ? Math.pow(10, this.gateDb / 20) : 0;
    const holdS = this.hold * sampleRate;
    // pitch ratio glides per block (128 frames) so a preset change never jumps
    this.pitch += (t.pitch - this.pitch) * 0.25;
    if (Math.abs(this.pitch - t.pitch) < 1e-4) this.pitch = t.pitch;
    const shifting = Math.abs(this.pitch - 1) > 0.001;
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

      x = sh.process(x, this.pitch, shifting);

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
    // the pitch shifter's real average delay, for the latency monitor (about 4 times a second)
    if (this.sinceMsg % 12288 < n) {
      const ms = Math.round((sh.avg / sampleRate) * 10000) / 10;
      if (ms !== this.pitchMsSent) { this.pitchMsSent = ms; this.port.postMessage({ pitchMs: ms }); }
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
