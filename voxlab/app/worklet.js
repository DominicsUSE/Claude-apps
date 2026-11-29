// VoxLab core voice processor (runs on the audio thread).
// Output channel 0: processed voice (gate, pitch shift, ring mod, whisper, bit crush).
// Output channel 1: the same input after the gate only, used as the "dry" voice.
class VoxCore extends AudioWorkletProcessor {
  constructor() {
    super();
    this.p = { pitch: 1, gateDb: -120, hold: 0.15, ring: 0, ringFreq: 40, whisper: 0, crush: 0 };
    this.size = 1 << 15;
    this.mask = this.size - 1;
    this.buf = new Float32Array(this.size);
    this.w = 0;
    this.win = Math.round(sampleRate * 0.045); // grain length for the pitch shifter
    this.phase = 0;
    this.env = 0;
    this.gain = 1;
    this.holdLeft = 0;
    this.ringPh = 0;
    this.crushCount = 0;
    this.crushHeld = 0;
    this.tick = 0;
    this.port.onmessage = (e) => Object.assign(this.p, e.data);
  }

  process(inputs, outputs) {
    const out = outputs[0];
    const wet = out[0];
    const dry = out[1];
    if (!wet) return true;
    const inp = inputs[0] && inputs[0][0];
    const n = wet.length;
    const p = this.p;
    const buf = this.buf;
    const mask = this.mask;
    const W = this.win;
    const att = Math.exp(-1 / (sampleRate * 0.002));
    const rel = Math.exp(-1 / (sampleRate * 0.06));
    const gateOn = p.gateDb > -119;
    const thr = Math.pow(10, p.gateDb / 20);
    const holdS = p.hold * sampleRate;
    const shifting = Math.abs(p.pitch - 1) > 0.001;
    const dphase = (1 - p.pitch) / W;
    const ringInc = (2 * Math.PI * p.ringFreq) / sampleRate;
    const crushLen = p.crush > 0 ? 1 + Math.floor(p.crush * 14) : 1;
    const levels = p.crush > 0 ? Math.pow(2, Math.max(3, 16 - p.crush * 13)) / 2 : 0;

    for (let i = 0; i < n; i++) {
      let x = inp ? inp[i] : 0;

      // noise gate / voice activation with hold time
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

      // granular pitch shifter: two crossfaded read heads over a circular buffer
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
          const s = Math.sin(Math.PI * ph);
          y += (s0 + (s1 - s0) * fr) * s * s;
        }
        x = y;
      }
      this.w = (this.w + 1) & mask;

      // ring modulation (robot / alien)
      if (p.ring > 0) {
        this.ringPh += ringInc;
        if (this.ringPh > 6.283185307) this.ringPh -= 6.283185307;
        x = x * (1 - p.ring) + x * Math.sin(this.ringPh) * p.ring;
      }

      // whisper: replace the voiced tone with shaped noise
      if (p.whisper > 0) {
        x = x * (1 - p.whisper) + x * (Math.random() * 2 - 1) * p.whisper * 1.8;
      }

      // bit crush (retro / synthetic)
      if (p.crush > 0) {
        if (this.crushCount <= 0) {
          this.crushHeld = Math.round(x * levels) / levels;
          this.crushCount = crushLen;
        }
        this.crushCount--;
        x = this.crushHeld;
      }

      wet[i] = x;
    }

    this.tick += n;
    if (this.tick >= 2048) {
      this.tick = 0;
      this.port.postMessage({ open: this.holdLeft > 0 });
    }
    return true;
  }
}

registerProcessor('vox-core', VoxCore);
