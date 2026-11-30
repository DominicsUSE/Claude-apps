// VoxLab native voice processor. A C++ port of the Web Audio engine (app/engine.js + app/worklet.js):
// same effect chain, same parameters, same formulas where Web Audio defines them.
// Real-time rules: everything is allocated in prepare(); process() never allocates, locks or blocks.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

namespace vox {

constexpr float kPi = 3.14159265358979f;
inline float dbToLin(float db) { return std::pow(10.0f, db / 20.0f); }
inline float linToDb(float x) { return x > 1e-6f ? 20.0f * std::log10(x) : -120.0f; }
inline float clampf(float v, float a, float b) { return v < a ? a : (v > b ? b : v); }

// ---------- biquad (RBJ cookbook, transposed direct form II) ----------
enum FilterType { kLowpass, kHighpass, kPeaking, kLowShelf, kHighShelf };
struct Biquad {
  float b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
  inline float run(float x) {
    float y = b0 * x + z1;
    z1 = b1 * x - a1 * y + z2;
    z2 = b2 * x - a2 * y;
    return y;
  }
  void set(FilterType t, float sr, float f, float q, float gainDb) {
    f = clampf(f, 5.0f, sr * 0.49f);
    const float A = std::pow(10.0f, gainDb / 40.0f), w = 2 * kPi * f / sr, c = std::cos(w), s = std::sin(w);
    float B0, B1, B2, A0, A1, A2;
    if (t == kLowpass || t == kHighpass || t == kPeaking) {
      const float alpha = s / (2 * q);
      if (t == kLowpass) { B0 = (1 - c) / 2; B1 = 1 - c; B2 = (1 - c) / 2; A0 = 1 + alpha; A1 = -2 * c; A2 = 1 - alpha; }
      else if (t == kHighpass) { B0 = (1 + c) / 2; B1 = -(1 + c); B2 = (1 + c) / 2; A0 = 1 + alpha; A1 = -2 * c; A2 = 1 - alpha; }
      else { B0 = 1 + alpha * A; B1 = -2 * c; B2 = 1 - alpha * A; A0 = 1 + alpha / A; A1 = -2 * c; A2 = 1 - alpha / A; }
    } else { // shelves with slope S = 1, as Web Audio does
      const float alpha = s / 2 * std::sqrt(2.0f), sa = 2 * std::sqrt(A) * alpha;
      if (t == kLowShelf) {
        B0 = A * ((A + 1) - (A - 1) * c + sa); B1 = 2 * A * ((A - 1) - (A + 1) * c); B2 = A * ((A + 1) - (A - 1) * c - sa);
        A0 = (A + 1) + (A - 1) * c + sa; A1 = -2 * ((A - 1) + (A + 1) * c); A2 = (A + 1) + (A - 1) * c - sa;
      } else {
        B0 = A * ((A + 1) + (A - 1) * c + sa); B1 = -2 * A * ((A - 1) + (A + 1) * c); B2 = A * ((A + 1) + (A - 1) * c - sa);
        A0 = (A + 1) - (A - 1) * c + sa; A1 = 2 * ((A - 1) - (A + 1) * c); A2 = (A + 1) - (A - 1) * c - sa;
      }
    }
    b0 = B0 / A0; b1 = B1 / A0; b2 = B2 / A0; a1 = A1 / A0; a2 = A2 / A0;
  }
};

// ---------- fixed-size delay line with linear interpolation ----------
struct Delay {
  std::vector<float> buf;
  int mask = 0, w = 0;
  void prepare(int maxSamples) {
    int n = 1;
    while (n < maxSamples + 4) n <<= 1;
    buf.assign(n, 0.0f);
    mask = n - 1;
    w = 0;
  }
  inline void push(float x) { buf[w] = x; w = (w + 1) & mask; }
  inline float read(float d) const { // d samples ago (d >= 1)
    const float r = (float)w - d;
    const int ri = (int)std::floor(r);
    const float fr = r - ri;
    const float s0 = buf[ri & mask], s1 = buf[(ri + 1) & mask];
    return s0 + (s1 - s0) * fr;
  }
};

// ---------- zero-lookahead compressor / limiter (port of vox-dyn) ----------
struct Dynamics {
  float env = 0, a = 0, r = 0, thr = 1, expo = 0, makeup = 1, knee = 1, span = 0;
  bool on = true, clip = false;
  void set(float sr, float thrDb, float ratio, float attS, float relS, float mk, bool clipOn, float ceilingDb) {
    a = std::exp(-1.0f / (sr * std::max(0.0001f, attS)));
    r = std::exp(-1.0f / (sr * std::max(0.001f, relS)));
    thr = dbToLin(thrDb);
    expo = 1.0f / std::max(1.0f, ratio) - 1.0f;
    makeup = mk;
    clip = clipOn;
    const float ceil = dbToLin(ceilingDb);
    knee = ceil * 0.85f;
    span = ceil - knee;
  }
  inline float gain(float peak) {
    env = peak > env ? a * env + (1 - a) * peak : r * env + (1 - r) * peak;
    return (on && env > thr ? std::pow(env / thr, expo) : 1.0f) * makeup;
  }
  inline float soft(float x) const {
    if (!clip || !on) return x;
    const float ax = x < 0 ? -x : x;
    if (ax <= knee) return x;
    const float y = knee + span * std::tanh((ax - knee) / span);
    return x < 0 ? -y : y;
  }
};

// ---------- algorithmic reverb (Freeverb-style; the Web Audio engine uses a generated convolution) ----------
struct Reverb {
  static constexpr int kCombs = 8, kAll = 4;
  std::array<Delay, kCombs> comb;
  std::array<Delay, kAll> allp;
  std::array<int, kCombs> cl{};
  std::array<int, kAll> al{};
  std::array<float, kCombs> fb{}, damp{};
  float sizeS = 0;
  void prepare(float sr) {
    static const int c[kCombs] = {1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617};
    static const int a[kAll] = {556, 441, 341, 225};
    for (int i = 0; i < kCombs; i++) { cl[i] = (int)(c[i] * sr / 44100.0f); comb[i].prepare(cl[i] + 2); }
    for (int i = 0; i < kAll; i++) { al[i] = (int)(a[i] * sr / 44100.0f); allp[i].prepare(al[i] + 2); }
  }
  void setSize(float sr, float seconds) {
    if (std::fabs(seconds - sizeS) < 0.01f) return;
    sizeS = seconds;
    for (int i = 0; i < kCombs; i++) fb[i] = std::pow(10.0f, -3.0f * (cl[i] / sr) / std::max(0.2f, seconds)); // -60 dB after `seconds`
  }
  inline float run(float x) {
    float out = 0;
    const float in = x * 0.015f;
    for (int i = 0; i < kCombs; i++) {
      const float y = comb[i].read((float)cl[i]);
      damp[i] = y * 0.7f + damp[i] * 0.3f;
      comb[i].push(in + damp[i] * fb[i]);
      out += y;
    }
    for (int i = 0; i < kAll; i++) {
      const float b = allp[i].read((float)al[i]);
      allp[i].push(out + b * 0.5f);
      out = b - out;
    }
    return out * 3.0f;
  }
};

// ---------- parameters (mirror of the app's voice settings and audio options) ----------
enum Module { kFilter, kEq, kFormant, kDistortion, kChorus, kFlanger, kEcho, kReverb, kCompressor, kModules };
struct Params {
  // voice
  float pitch = 0, formant = 0, bass = 0, treble = 0, clarity = 0, eq[5] = {0, 0, 0, 0, 0}, lowCut = 20, highCut = 20000;
  float distortion = 0, chorus = 0, flanger = 0, echo = 0, delay = 0.25f, feedback = 0.35f, reverb = 0, reverbSize = 2.2f;
  float compression = 0.3f, ring = 0, ringFreq = 40, whisper = 0, crush = 0, volume = 1, balance = 0;
  int order[kModules] = {kFilter, kEq, kFormant, kDistortion, kChorus, kFlanger, kEcho, kReverb, kCompressor};
  // audio options
  bool changerOn = true, muted = false, pttHeld = false, noiseReduction = true, limiter = true;
  int mode = 0; // 0 open mic, 1 push-to-talk, 2 voice activation
  float intensity = 1, vadDb = -45, inputVol = 1, master = 1, limitDb = -3, limitRelease = 0.08f, pitchXfadeMs = 2.5f;
};

inline bool moduleActive(int k, const Params& v) {
  switch (k) {
    case kFilter: return v.lowCut > 25 || v.highCut < 19000;
    case kEq: { bool any = v.bass != 0 || v.treble != 0 || v.clarity != 0; for (float e : v.eq) any = any || e != 0; return any; }
    case kFormant: return v.formant != 0;
    case kDistortion: return v.distortion > 0;
    case kChorus: return v.chorus > 0;
    case kFlanger: return v.flanger > 0;
    case kEcho: return v.echo > 0;
    case kReverb: return v.reverb > 0;
    case kCompressor: return v.compression > 0;
  }
  return false;
}

// One-pole smoother toward a target (per sample).
struct Smooth {
  float v = 0, t = 0;
  inline float next(float g) { v += (t - v) * g; return v; }
};

// Low-latency pitch shifter (the same algorithm as Shifter in app/worklet.js).
// One read head moves through a short delay line at the pitch ratio. When the delay runs out (pitch up) or
// grows past about one pitch period (pitch down), the head jumps by a whole waveform period to the spot that
// matches best (energy-matched cross-correlation, as in WSOLA) and crossfades there. The delay stays near
// half a pitch period (about 2.5-6 ms for speech) instead of half of a fixed 25-50 ms window, and because
// splices land on matching waveform they do not warble. No allocation after prepare().
class Shifter {
 public:
  void prepare(float sampleRate) {
    sr = sampleRate;
    buf.assign(kSize, 0.0f);
    tmin = (int)std::lround(sr * 0.002); tmax = (int)std::lround(sr * 0.015);
    cor.assign(tmax + 1, 0.0f);
    period = (int)std::lround(sr * 0.006); half = (int)std::lround(sr * 0.0005);
    for (int i = 0; i <= kWinN; i++) { const double v = std::sin(kPi * i / kWinN); win[i] = (float)(v * v); }
    w = 0; rp = op = 0; fade = 0; fl = 1; mix = 0; avg = 0;
    ahead = (int)std::lround(sr * 0.001); // pitch up: the fading-out head may run at most 1 ms ahead
    setXfade(2.5f);
  }
  void setXfade(float ms) { L = std::max(16, std::min((int)(sr * 0.005f), (int)std::lround(sr * ms / 1000.0f))); }
  double avgDelayMs() const { return avg / sr * 1000.0; }

  float process(float x, double r, bool on) {
    buf[(size_t)(w & kMask)] = x;
    w++;
    if (!on && mix <= 0) { rp = (double)(w - 3); fade = 0; avg = 0; return x; }
    r = std::min(2.0, std::max(0.5, r));
    // Pitch up: during a crossfade the fading-out head runs ahead by f*(r-1), so the crossfade is shortened at
    // large ratios to keep that under 1 ms. The smallest safe delay is that run-ahead plus 2 samples.
    const int f = r > 1 ? std::max(16, std::min(L, (int)std::floor(ahead / (r - 1)))) : L;
    const int dmin = r > 1 ? (int)std::ceil(f * (r - 1)) + 2 : 2;
    mix = on ? std::min(1.0f, mix + 1.0f / L) : std::max(0.0f, mix - 1.0f / L);
    float y = read(rp);
    if (fade > 0) {
      const float g = win[(int)((float)(fl - fade) / fl * (kWinN / 2))];
      y = y * g + read(op) * (1 - g);
      op += r; fade--;
    }
    rp += r;
    const double d = (double)(w - 1) - rp; // current delay in samples
    if (std::fabs(x) > 1e-3f) avg += (d - avg) * 0.0005; // average while there is voice, not over silent gaps
    if (fade == 0) {
      if (d < 1 || d > kSize / 2) rp = (double)(w - 1 - dmin); // never expected; keeps the head valid
      else if (r > 1.0005 && d < dmin) { // pitch up: delay ran out, jump back about one period
        const int lo = std::max(tmin, (int)std::ceil((f + 1) * (r - 1)) + 1);
        const int J = search((int64_t)std::floor(rp), lo, std::max(lo, tmax), -1, true);
        op = rp; rp -= J; fade = fl = f; period = J;
      } else if (r < 0.9995 && d > dmin + period + half) { // pitch down: delay grew by a period
        // measure the period on the audio just behind the head (full range), then skip forward by the best match
        // within half a millisecond of it
        const int64_t base = (int64_t)std::floor(rp); const int room = (int)std::floor(d - dmin);
        const int P = search(base, tmin, tmax, -1, true);
        period = P;
        if (room >= P + half || room >= tmax) {
          const int J = search(base, std::max(tmin, P - half), std::min(room, P + half), 1, false);
          op = rp; rp += J; fade = fl = L;
        }
      }
    }
    return x * (1 - mix) + y * mix;
  }

 private:
  static constexpr int kSize = 1 << 15, kWinN = 4096;
  static constexpr int64_t kMask = kSize - 1;
  inline float at(int64_t i) const { return buf[(size_t)(i & kMask)]; }
  inline float read(double pos) const { const int64_t i = (int64_t)std::floor(pos); const float f = (float)(pos - (double)i); const float a = at(i); return a + (at(i + 1) - a) * f; }

  // Best jump J in [lo, hi]: compares the L samples just before the read head (base) - audio that has already
  // been played - with the L samples J earlier (dir -1) or later (dir +1). Matching on the past means the head
  // never has to stay a crossfade ahead of the newest audio, so the crossfade adds no delay. first = true: the smallest J within 90 % of the best match, moved to the top of
  // its peak (one waveform period rather than two); first = false: the best match. Sets lastC.
  int search(int64_t base, int lo, int hi, int dir, bool first) {
    double ea = 0, eb = 0; float best = -2; int bestJ = lo;
    const int64_t ref = base - L;
    for (int k = 0; k < L; k++) { const double v = at(ref + k); ea += v * v; }
    if (ea < 1e-9 * L) { lastC = 1; return lo; } // silence: any jump is clean; take the shortest
    int64_t st = ref + (int64_t)dir * lo;
    for (int k = 0; k < L; k++) { const double v = at(st + k); eb += v * v; }
    for (int J = lo; J <= hi; J++) {
      double xy = 0;
      for (int k = 0; k < L; k++) xy += (double)at(ref + k) * at(st + k);
      const float c = (float)(2 * xy / (ea + eb + 1e-12)); // like normalised correlation, but a quieter or louder segment (e.g. the silence before a word) also scores low
      cor[J] = c;
      if (c > best) { best = c; bestJ = J; }
      if (dir < 0) { const double v = at(st - 1), u = at(st - 1 + L); eb += v * v - u * u; st--; }
      else { const double v = at(st), u = at(st + L); eb += u * u - v * v; st++; }
      if (eb < 0) eb = 0;
    }
    lastC = best;
    if (best < 0.1f) return lo; // nothing matches (e.g. the start of a word): take the shortest jump
    if (!first) return bestJ;
    const float thr = best * 0.9f; // first lag over the threshold, then up to the top of that peak
    for (int J = lo; J <= hi; J++) if (cor[J] >= thr) { while (J < hi && cor[J + 1] > cor[J]) J++; return J; }
    return bestJ;
  }

  float sr = 48000;
  std::vector<float> buf, cor;
  float win[kWinN + 1] = {};
  int64_t w = 0; double rp = 0, op = 0, avg = 0;
  int fade = 0, fl = 1, ahead = 48, L = 120, tmin = 96, tmax = 720, period = 288, half = 24;
  float mix = 0, lastC = 0;
};

class Processor {
 public:
  void prepare(float sampleRate) {
    sr = sampleRate;
    glide = 1.0f - std::exp(-1.0f / (sr * 0.03f));
    glideFast = 1.0f - std::exp(-1.0f / (sr * 0.01f));
    shifter.prepare(sr);
    ch1.prepare((int)(sr * 0.1f)); ch2.prepare((int)(sr * 0.1f));
    fl.prepare((int)(sr * 0.05f));
    echoLine.prepare((int)(sr * 2.0f));
    rev.prepare(sr);
    noiseState = 0x12345678u;
    applied = Params();
    applied.order[0] = -1; // force a full update on the first block
    update(Params(), true);
  }

  // Called by the audio thread at block boundaries with the latest parameters.
  void update(const Params& p, bool instant = false) {
    const bool first = applied.order[0] == -1;
    P = p;
    for (int k = 0; k < kModules; k++) active[k] = moduleActive(k, p);
    // filters (recomputed only when something changed)
    if (first || p.lowCut != applied.lowCut || p.highCut != applied.highCut) {
      const float lo = p.lowCut <= 25 ? 10 : p.lowCut, hi = p.highCut >= 19000 ? sr * 0.45f : p.highCut;
      hp1.set(kHighpass, sr, lo, 0.707f, 0); hp2.set(kHighpass, sr, lo, 0.707f, 0); // coefficients only; filter state is kept
      lp1.set(kLowpass, sr, hi, 0.707f, 0); lp2.set(kLowpass, sr, hi, 0.707f, 0);
    }
    static const float bands[5] = {80, 250, 1000, 3000, 8000};
    eqLow.set(kLowShelf, sr, 200, 0.707f, p.bass);
    eqHigh.set(kHighShelf, sr, 4000, 0.707f, p.treble);
    pres.set(kPeaking, sr, 3200, 0.9f, p.clarity * 9);
    for (int i = 0; i < 5; i++) eqB[i].set(kPeaking, sr, bands[i], 1.1f, p.eq[i]);
    const float ratio = std::pow(2.0f, p.formant / 12.0f), fg = clampf(std::fabs(p.formant) * 0.8f, 0, 9), sg = p.formant > 0 ? 1.0f : (p.formant < 0 ? -1.0f : 0.0f);
    static const float fb[3] = {500, 1500, 2500};
    for (int i = 0; i < 3; i++) fpk[i].set(kPeaking, sr, fb[i] * ratio, 2.2f, fg);
    ftLo.set(kLowShelf, sr, 350, 0.707f, -sg * fg * 0.7f);
    ftHi.set(kHighShelf, sr, 2200, 0.707f, sg * fg * 0.7f);
    distK = p.distortion * 120;
    distTone.set(kLowpass, sr, 6500, 0.707f, 0);
    echoLp.set(kLowpass, sr, 3800, 0.707f, 0);
    if (p.reverb > 0) rev.setSize(sr, clampf(p.reverbSize, 0.3f, 8));
    const float thrDb = -6 - p.compression * 36, ratioC = 1 + p.compression * 11;
    comp.set(sr, thrDb, ratioC, 0.003f, 0.2f, std::pow(10.0f, (-thrDb * (1 - 1 / ratioC) * 0.45f) / 20.0f), false, 0);
    lim.on = p.limiter;
    lim.set(sr, p.limitDb - 1, 20, 0.0008f, clampf(p.limitRelease, 0.01f, 1), 1, true, std::min(-0.1f, p.limitDb + 0.5f));
    shifter.setXfade(p.pitchXfadeMs);
    // gate
    float gateDb = -120, hold = 0.15f;
    if (p.noiseReduction) gateDb = -52;
    if (p.mode == 2) { gateDb = std::max(gateDb, p.vadDb); hold = 0.45f; }
    gateOn = gateDb > -119; gateThr = dbToLin(gateDb); holdS = hold * sr;
    // smoothed targets
    const float amt = p.distortion;
    sDistWet.t = amt > 0 ? std::min(1.0f, 0.25f + amt) / (1 + amt * 1.5f) : 0; sDistDry.t = 1 - std::min(0.9f, amt * 1.2f);
    sChWet.t = p.chorus * 0.9f; sChDry.t = 1 - p.chorus * 0.9f * 0.3f;
    sFlWet.t = p.flanger * 0.8f; sFlDry.t = 1 - p.flanger * 0.8f * 0.3f;
    sEcWet.t = p.echo * 0.8f; sEcDry.t = 1 - p.echo * 0.8f * 0.15f;
    sRvWet.t = p.reverb * 1.1f; sRvDry.t = 1 - p.reverb * 1.1f * 0.45f;
    sRing.t = p.ring; sWhisper.t = p.whisper; sCrush.t = p.crush;
    sEchoDelay.t = clampf(p.delay, 0.02f, 1.5f) * sr; sEchoFb.t = clampf(p.feedback, 0, 0.9f);
    sVol.t = clampf(p.volume, 0, 2); sMaster.t = p.master; sInput.t = p.inputVol;
    const float wetAmt = p.changerOn ? p.intensity : 0;
    sWet.t = wetAmt; sDry.t = 1 - wetAmt;
    const bool open = !p.muted && (p.mode != 1 || p.pttHeld);
    sTalk.t = open ? 1.0f : 0.0f;
    const float pan = clampf(p.balance, -1, 1), x = (pan + 1) * 0.5f;
    sPanL.t = std::cos(x * kPi / 2); sPanR.t = std::sin(x * kPi / 2);
    targetPitch = std::pow(2.0f, p.pitch / 12.0f);
    if (instant || first) {
      for (Smooth* s : {&sDistWet, &sDistDry, &sChWet, &sChDry, &sFlWet, &sFlDry, &sEcWet, &sEcDry, &sRvWet, &sRvDry, &sRing, &sWhisper, &sCrush,
                        &sEchoDelay, &sEchoFb, &sVol, &sMaster, &sInput, &sWet, &sDry, &sTalk, &sPanL, &sPanR}) s->v = s->t;
      pitch = targetPitch;
    }
    applied = p;
  }

  // Processes n mono input samples into interleaved stereo output (2*n floats).
  // Returns the input peak; the output peak is in lastOutPeak.
  float process(const float* in, float* outLR, int n) {
    // pitch ratio glides per block, as in the worklet
    pitch += (targetPitch - pitch) * 0.25f;
    if (std::fabs(pitch - targetPitch) < 1e-4f) pitch = targetPitch;
    const bool shifting = std::fabs(pitch - 1) > 0.001f;
    const float ringInc = 2 * kPi * P.ringFreq / sr;
    float inPeak = 0, outPeak = 0;
    for (int i = 0; i < n; i++) {
      float x = in[i] * sInput.next(glideFast);
      const float ax = std::fabs(x);
      if (ax > inPeak) inPeak = ax;
      // gate / voice activation
      if (gateOn) {
        env = ax > env ? 0.9895f * env + 0.0105f * ax : 0.99965f * env + 0.00035f * ax;
        if (env > gateThr) holdLeft = holdS; else if (holdLeft > 0) holdLeft -= 1;
        const float target = holdLeft > 0 ? 1.0f : 0.0f;
        gate += (target - gate) * (target > gate ? 0.02f : 0.0012f);
        x *= gate;
      } else { gate = 1; holdLeft = 1; }
      gateOpen = holdLeft > 0;
      const float dry = x;
      x = shifter.process(x, pitch, shifting);
      // robot, whisper, retro
      const float ringA = sRing.next(glide);
      if (ringA > 1e-4f) { ringPh += ringInc; if (ringPh > 2 * kPi) ringPh -= 2 * kPi; x = x * (1 - ringA) + x * std::sin(ringPh) * ringA; }
      const float wh = sWhisper.next(glide);
      if (wh > 1e-4f) x = x * (1 - wh) + x * noise() * wh * 1.8f;
      const float cr = sCrush.next(glide);
      if (cr > 0.002f) {
        if (crushCount <= 0) { const float lv = std::pow(2.0f, std::max(3.0f, 16 - cr * 13)) / 2; crushHeld = std::round(x * lv) / lv; crushCount = 1 + (int)(cr * 14); }
        crushCount--;
        x = crushHeld;
      }
      // effect chain in the chosen order; inactive modules are skipped
      for (int oi = 0; oi < kModules; oi++) x = runModule(P.order[oi], x);
      // mix, volume, talk gate, balance, master, limiter
      float v = x * sWet.next(glide) + dry * sDry.next(glide);
      v *= sVol.next(glide) * sTalk.next(0.002f);
      const float m = sMaster.next(glideFast);
      float L = v * sPanL.next(glide) * m, R = v * sPanR.next(glide) * m;
      const float pk = std::max(std::fabs(L), std::fabs(R));
      const float g = lim.gain(pk);
      L = lim.soft(L * g); R = lim.soft(R * g);
      outLR[2 * i] = L; outLR[2 * i + 1] = R;
      const float op = std::max(std::fabs(L), std::fabs(R));
      if (op > outPeak) outPeak = op;
    }
    lastOutPeak = outPeak;
    return inPeak;
  }

  float lastOutPeak = 0;
  bool gateOpen = false;
  double pitchDelayMs() const { return shifter.avgDelayMs(); }

 private:
  inline float noise() { noiseState ^= noiseState << 13; noiseState ^= noiseState >> 17; noiseState ^= noiseState << 5; return (noiseState / 4294967296.0f) * 2 - 1; }

  inline float runModule(int k, float x) {
    switch (k) {
      case kFilter: if (!active[kFilter]) return x; return lp2.run(lp1.run(hp2.run(hp1.run(x))));
      case kEq: { if (!active[kEq]) return x; x = eqLow.run(x); for (auto& b : eqB) x = b.run(x); return pres.run(eqHigh.run(x)); }
      case kFormant: { if (!active[kFormant]) return x; for (auto& b : fpk) x = b.run(x); return ftHi.run(ftLo.run(x)); }
      case kDistortion: {
        const float w = sDistWet.next(glide), d = sDistDry.next(glide);
        if (!active[kDistortion] && w < 1e-4f) return x;
        const float c = clampf(x, -1, 1), sh = ((1 + distK) * c) / (1 + distK * std::fabs(c));
        return x * d + distTone.run(sh) * w;
      }
      case kChorus: {
        const float w = sChWet.next(glide), d = sChDry.next(glide);
        lfo1 += 1.1f / sr; if (lfo1 >= 1) lfo1 -= 1;
        lfo2 += 0.73f / sr; if (lfo2 >= 1) lfo2 -= 1;
        ch1.push(x); ch2.push(x);
        if (!active[kChorus] && w < 1e-4f) return x;
        const float y = ch1.read((0.024f + 0.004f * std::sin(2 * kPi * lfo1)) * sr) + ch2.read((0.017f + 0.003f * std::sin(2 * kPi * lfo2)) * sr);
        return x * d + y * 0.5f * w;
      }
      case kFlanger: {
        const float w = sFlWet.next(glide), d = sFlDry.next(glide);
        lfo3 += 0.25f / sr; if (lfo3 >= 1) lfo3 -= 1;
        if (!active[kFlanger] && w < 1e-4f) { fl.push(x); return x; }
        const float y = fl.read((0.0055f + 0.0025f * std::sin(2 * kPi * lfo3)) * sr);
        fl.push(x + y * 0.6f);
        return x * d + y * w;
      }
      case kEcho: {
        const float w = sEcWet.next(glide), d = sEcDry.next(glide), dl = sEchoDelay.next(0.0005f), fbk = sEchoFb.next(glide);
        if (!active[kEcho] && w < 1e-4f) { echoLine.push(0); return x; }
        const float y = echoLine.read(dl);
        echoLine.push(x + echoLp.run(y) * fbk);
        return x * d + y * w;
      }
      case kReverb: {
        const float w = sRvWet.next(glide), d = sRvDry.next(glide);
        if (!active[kReverb] && w < 1e-4f) return x;
        return x * d + rev.run(x) * w;
      }
      case kCompressor: { if (!active[kCompressor]) return x; return x * comp.gain(std::fabs(x)); }
    }
    return x;
  }

  float sr = 48000, glide = 0.001f, glideFast = 0.002f;
  Params P, applied;
  bool active[kModules] = {};
  // gate
  bool gateOn = false; float gateThr = 0, holdS = 0, holdLeft = 0, env = 0, gate = 1;
  // pitch
  Shifter shifter; float pitch = 1, targetPitch = 1;
  float ringPh = 0; uint32_t noiseState = 1; int crushCount = 0; float crushHeld = 0;
  // modules
  Biquad hp1, hp2, lp1, lp2, eqLow, eqHigh, pres, eqB[5], fpk[3], ftLo, ftHi, distTone, echoLp;
  float distK = 0;
  Delay ch1, ch2, fl, echoLine;
  float lfo1 = 0, lfo2 = 0, lfo3 = 0;
  Reverb rev;
  Dynamics comp, lim;
  Smooth sDistWet, sDistDry, sChWet, sChDry, sFlWet, sFlDry, sEcWet, sEcDry, sRvWet, sRvDry, sRing, sWhisper, sCrush, sEchoDelay, sEchoFb,
      sVol, sMaster, sInput, sWet, sDry, sTalk, sPanL, sPanR;
};

}  // namespace vox
