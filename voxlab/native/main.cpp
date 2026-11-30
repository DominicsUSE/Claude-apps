// voxlab-audio: VoxLab's native low-latency voice engine (Windows WASAPI).
//
// Started by the VoxLab desktop app as a child process. It reads one command per line on stdin and
// writes one JSON event per line on stdout. It has no network code and writes no files.
//
// Commands:
//   devices                               list capture and render endpoints
//   start <in> <out> <mode> <period>      mode: lowlat | exclusive | shared; period in frames (0 = smallest)
//   set <key> <value> [<key> <value>...]  voice/option parameters (same names as the app)
//   measure [runs]                        hardware round-trip measurement (click out, listen in)
//   stop | quit
//
// Offline modes (used by the tests on any OS, no audio device needed):
//   voxlab-audio --process <in.f32> <out.f32> <rate> [key=value...]   mono float32 in, stereo float32 out
//   voxlab-audio --bench <seconds> <rate> [key=value...]              DSP cost per 128-frame block
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <fstream>
#include <iostream>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#include "dsp.h"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <fcntl.h>
#include <io.h>
#include <windows.h>
#include <initguid.h>
#include <audioclient.h>
#include <avrt.h>
#include <functiondiscoverykeys_devpkey.h>
#include <mmdeviceapi.h>
#include <mmreg.h>
#endif

static const char* kVersion = "1.0.0";

// ---------- output ----------
static std::mutex gOutMx;
static void emit(const std::string& json) {
  std::lock_guard<std::mutex> lk(gOutMx);
  std::fwrite(json.data(), 1, json.size(), stdout);
  std::fputc('\n', stdout);
  std::fflush(stdout);
}
static std::string jstr(const std::string& s) {
  std::string o = "\"";
  for (unsigned char c : s) {
    if (c == '"') o += "\\\"";
    else if (c == '\\') o += "\\\\";
    else if (c < 0x20) { char b[8]; std::snprintf(b, sizeof b, "\\u%04x", c); o += b; }
    else o += (char)c;
  }
  return o + "\"";
}
[[maybe_unused]] static std::string num(double v, int prec = 2) {
  if (!std::isfinite(v)) return "null";
  char b[64]; std::snprintf(b, sizeof b, "%.*f", prec, v); return b;
}
static void emitError(const std::string& msg) { emit("{\"event\":\"error\",\"message\":" + jstr(msg) + "}"); }

// ---------- parameters ----------
static const char* kModuleNames[vox::kModules] = {"filter", "eq", "formant", "distortion", "chorus", "flanger", "echo", "reverb", "compressor"};
static const char* kPitchWindows[3][2] = {{"fast", "1.5"}, {"balanced", "2.5"}, {"smooth", "4"}}; // splice crossfade, ms

static bool setParam(vox::Params& p, const std::string& k, const std::string& v) {
  auto f = [&](float& dst, float lo, float hi) { char* e; double d = std::strtod(v.c_str(), &e); if (e == v.c_str() || !std::isfinite(d)) return false; dst = vox::clampf((float)d, lo, hi); return true; };
  auto b = [&](bool& dst) { dst = v == "1" || v == "true"; return true; };
  if (k == "pitch") return f(p.pitch, -24, 24);
  if (k == "formant") return f(p.formant, -24, 24);
  if (k == "bass") return f(p.bass, -24, 24);
  if (k == "treble") return f(p.treble, -24, 24);
  if (k == "clarity") return f(p.clarity, 0, 1);
  if (k == "lowCut") return f(p.lowCut, 10, 20000);
  if (k == "highCut") return f(p.highCut, 100, 24000);
  if (k == "distortion") return f(p.distortion, 0, 1);
  if (k == "chorus") return f(p.chorus, 0, 1);
  if (k == "flanger") return f(p.flanger, 0, 1);
  if (k == "echo") return f(p.echo, 0, 1);
  if (k == "delay") return f(p.delay, 0.02f, 1.5f);
  if (k == "feedback") return f(p.feedback, 0, 0.9f);
  if (k == "reverb") return f(p.reverb, 0, 1);
  if (k == "reverbSize") return f(p.reverbSize, 0.3f, 8);
  if (k == "compression") return f(p.compression, 0, 1);
  if (k == "ring") return f(p.ring, 0, 1);
  if (k == "ringFreq") return f(p.ringFreq, 1, 2000);
  if (k == "whisper") return f(p.whisper, 0, 1);
  if (k == "crush") return f(p.crush, 0, 1);
  if (k == "volume") return f(p.volume, 0, 2);
  if (k == "balance") return f(p.balance, -1, 1);
  if (k == "intensity") return f(p.intensity, 0, 1);
  if (k == "vadDb") return f(p.vadDb, -90, 0);
  if (k == "inputVol") return f(p.inputVol, 0, 4);
  if (k == "master") return f(p.master, 0, 2);
  if (k == "limitDb") return f(p.limitDb, -24, 0);
  if (k == "limitRelease") return f(p.limitRelease, 0.01f, 1);
  if (k == "changerOn") return b(p.changerOn);
  if (k == "muted") return b(p.muted);
  if (k == "pttHeld") return b(p.pttHeld);
  if (k == "noiseReduction") return b(p.noiseReduction);
  if (k == "limiter") return b(p.limiter);
  if (k == "mode") { p.mode = v == "ptt" ? 1 : v == "vad" ? 2 : 0; return true; }
  if (k == "pitchWindow") {
    for (auto& w : kPitchWindows) {
      if (v == w[0]) { p.pitchXfadeMs = (float)std::atof(w[1]); return true; }
    }
    return false;
  }
  if (k == "eq") {
    std::stringstream ss(v); std::string t; int i = 0;
    while (std::getline(ss, t, ',') && i < 5) { char* e; double d = std::strtod(t.c_str(), &e); if (e == t.c_str()) return false; p.eq[i++] = vox::clampf((float)d, -24, 24); }
    return i == 5;
  }
  if (k == "order") {
    std::stringstream ss(v); std::string t; int i = 0, out[vox::kModules]; bool seen[vox::kModules] = {};
    while (std::getline(ss, t, ',') && i < vox::kModules) {
      int m = -1;
      for (int j = 0; j < vox::kModules; j++) {
        if (t == kModuleNames[j]) m = j;
      }
      if (m < 0 || seen[m]) return false;
      seen[m] = true;
      out[i++] = m;
    }
    for (int j = 0; j < vox::kModules; j++) if (!seen[j]) out[i++] = j;
    std::memcpy(p.order, out, sizeof out);
    return true;
  }
  return false;
}

static std::vector<std::string> split(const std::string& line) {
  std::vector<std::string> t; std::stringstream ss(line); std::string w;
  while (ss >> w) t.push_back(w);
  return t;
}

// Parameters are written by the control thread and picked up by the audio thread at block
// boundaries. The audio thread only ever try_locks, so it can never wait on the control thread.
static std::mutex gParamMx;
static vox::Params gParams;
static std::atomic<unsigned> gParamSeq{1};

// ---------- offline modes ----------
static int offlineProcess(int argc, char** argv) {
  if (argc < 5) { std::fprintf(stderr, "usage: --process in.f32 out.f32 rate [k=v...]\n"); return 2; }
  const float sr = (float)std::atof(argv[4]);
  vox::Params p;
  for (int i = 5; i < argc; i++) { std::string a = argv[i]; auto eq = a.find('='); if (eq == std::string::npos || !setParam(p, a.substr(0, eq), a.substr(eq + 1))) { std::fprintf(stderr, "bad param %s\n", argv[i]); return 2; } }
  std::ifstream in2(argv[2], std::ios::binary | std::ios::ate);
  if (!in2) { std::fprintf(stderr, "cannot read %s\n", argv[2]); return 2; }
  const size_t bytes = (size_t)in2.tellg(); in2.seekg(0);
  std::vector<float> mono(bytes / 4);
  in2.read((char*)mono.data(), (std::streamsize)(mono.size() * 4));
  vox::Processor dsp; dsp.prepare(sr); dsp.update(p, true);
  std::vector<float> out(mono.size() * 2);
  double pd = 0; long pn = 0;
  for (size_t i = 0; i < mono.size(); i += 128) {
    const int n = (int)std::min<size_t>(128, mono.size() - i);
    dsp.process(mono.data() + i, out.data() + 2 * i, n);
    if (i > mono.size() / 4) { pd += dsp.pitchDelayMs(); pn++; }
  }
  std::ofstream o(argv[3], std::ios::binary); o.write((const char*)out.data(), (std::streamsize)(out.size() * 4));
  std::printf("{\"pitchDelayMs\":%.3f}\n", pn ? pd / pn : 0.0); // the shifter's own average delay report
  return 0;
}

static int offlineBench(int argc, char** argv) {
  if (argc < 4) return 2;
  const double seconds = std::atof(argv[2]); const float sr = (float)std::atof(argv[3]);
  vox::Params p;
  for (int i = 4; i < argc; i++) { std::string a = argv[i]; auto eq = a.find('='); if (eq != std::string::npos) setParam(p, a.substr(0, eq), a.substr(eq + 1)); }
  vox::Processor dsp; dsp.prepare(sr); dsp.update(p, true);
  float in[128], out[256]; double ph = 0;
  const long blocks = (long)(seconds * sr / 128);
  auto t0 = std::chrono::steady_clock::now();
  for (long b = 0; b < blocks; b++) { for (int i = 0; i < 128; i++) in[i] = 0.5f * (float)std::sin(ph += 0.06); dsp.process(in, out, 128); }
  const double us = std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t0).count() / blocks;
  std::printf("{\"usPerBlock\":%.3f,\"budgetPct\":%.3f,\"blocks\":%ld}\n", us, us / (128.0 / sr * 1e6) * 100, blocks);
  return 0;
}

#ifdef _WIN32
// =====================================================================================
// WASAPI backend
// =====================================================================================
static const GUID kSubFloat = {0x00000003, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
static const GUID kSubPcm = {0x00000001, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};

template <class T> static void rel(T*& p) { if (p) { p->Release(); p = nullptr; } }
static std::string utf8(const wchar_t* w) {
  if (!w) return "";
  int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  std::string s(n > 0 ? n - 1 : 0, '\0');
  if (n > 1) WideCharToMultiByte(CP_UTF8, 0, w, -1, &s[0], n, nullptr, nullptr);
  return s;
}
static std::wstring wide(const std::string& s) {
  int n = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, nullptr, 0);
  std::wstring w(n > 0 ? n - 1 : 0, L'\0');
  if (n > 1) MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, &w[0], n);
  return w;
}
static std::string hrText(HRESULT hr) {
  switch (hr) {
    case AUDCLNT_E_DEVICE_IN_USE: return "The device is being used by another app in exclusive mode.";
    case AUDCLNT_E_EXCLUSIVE_MODE_NOT_ALLOWED: return "Exclusive mode is turned off for this device (Windows Sound settings > device > Advanced).";
    case AUDCLNT_E_UNSUPPORTED_FORMAT: return "The device does not support a usable audio format.";
    case AUDCLNT_E_DEVICE_INVALIDATED: return "The device was disconnected.";
    case AUDCLNT_E_ENDPOINT_CREATE_FAILED: return "Windows could not open the device.";
    case AUDCLNT_E_SERVICE_NOT_RUNNING: return "The Windows Audio service is not running.";
    case E_ACCESSDENIED: return "Access was denied. Check Windows Settings > Privacy & security > Microphone (allow desktop apps).";
    case E_NOTFOUND: return "The device was not found.";
  }
  char b[64]; std::snprintf(b, sizeof b, "Windows audio error 0x%08lx", (unsigned long)hr); return b;
}

struct Fmt { bool isFloat = true; int bits = 32, container = 32, ch = 2, rate = 48000; };
static Fmt describe(const WAVEFORMATEX* w) {
  Fmt f; f.ch = w->nChannels; f.rate = (int)w->nSamplesPerSec; f.container = w->wBitsPerSample; f.bits = w->wBitsPerSample;
  if (w->wFormatTag == WAVE_FORMAT_EXTENSIBLE) {
    auto x = (const WAVEFORMATEXTENSIBLE*)w;
    f.isFloat = IsEqualGUID(x->SubFormat, kSubFloat);
    f.bits = x->Samples.wValidBitsPerSample ? x->Samples.wValidBitsPerSample : w->wBitsPerSample;
  } else f.isFloat = w->wFormatTag == WAVE_FORMAT_IEEE_FLOAT;
  return f;
}
static WAVEFORMATEXTENSIBLE makeFmt(bool isFloat, int container, int valid, int ch, int rate) {
  WAVEFORMATEXTENSIBLE x = {};
  x.Format.wFormatTag = WAVE_FORMAT_EXTENSIBLE; x.Format.nChannels = (WORD)ch; x.Format.nSamplesPerSec = rate;
  x.Format.wBitsPerSample = (WORD)container; x.Format.nBlockAlign = (WORD)(ch * container / 8);
  x.Format.nAvgBytesPerSec = rate * x.Format.nBlockAlign; x.Format.cbSize = 22;
  x.Samples.wValidBitsPerSample = (WORD)valid;
  x.dwChannelMask = ch == 1 ? SPEAKER_FRONT_CENTER : ch == 2 ? (SPEAKER_FRONT_LEFT | SPEAKER_FRONT_RIGHT) : 0;
  x.SubFormat = isFloat ? kSubFloat : kSubPcm;
  return x;
}
static inline float readSample(const BYTE* p, const Fmt& f) {
  if (f.isFloat) return *(const float*)p;
  if (f.container == 16) return *(const int16_t*)p / 32768.0f;
  if (f.container == 24) { int32_t v = (p[0] << 8) | (p[1] << 16) | (p[2] << 24); return v / 2147483648.0f; }
  return *(const int32_t*)p / 2147483648.0f;
}
static inline void writeSample(BYTE* p, const Fmt& f, float v) {
  v = vox::clampf(v, -1.0f, 1.0f);
  if (f.isFloat) { *(float*)p = v; return; }
  if (f.container == 16) { *(int16_t*)p = (int16_t)std::lrint(v * 32767.0f); return; }
  const int32_t s = (int32_t)std::llrint((double)v * 2147483647.0);
  if (f.container == 24) { p[0] = (BYTE)(s >> 8); p[1] = (BYTE)(s >> 16); p[2] = (BYTE)(s >> 24); return; }
  *(int32_t*)p = s;
}

struct Stream {
  IMMDevice* dev = nullptr; IAudioClient* ac = nullptr; IAudioRenderClient* rc = nullptr; IAudioCaptureClient* cc = nullptr; IAudioClock* clock = nullptr;
  HANDLE ev = nullptr; Fmt fmt; UINT32 bufFrames = 0, periodFrames = 0; bool exclusive = false; std::string modeUsed, name; double latencyMs = 0;
  void close() {
    if (ac) ac->Stop();
    rel(rc); rel(cc); rel(clock); rel(ac); rel(dev);
    if (ev) { CloseHandle(ev); ev = nullptr; }
  }
};

static IMMDeviceEnumerator* enumerator() {
  IMMDeviceEnumerator* en = nullptr;
  CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, __uuidof(IMMDeviceEnumerator), (void**)&en);
  return en;
}
static std::string friendlyName(IMMDevice* d) {
  IPropertyStore* ps = nullptr; std::string n;
  if (SUCCEEDED(d->OpenPropertyStore(STGM_READ, &ps))) {
    PROPVARIANT pv; PropVariantInit(&pv);
    if (SUCCEEDED(ps->GetValue(PKEY_Device_FriendlyName, &pv)) && pv.vt == VT_LPWSTR) n = utf8(pv.pwszVal);
    PropVariantClear(&pv); ps->Release();
  }
  return n;
}

static void listDevices() {
  IMMDeviceEnumerator* en = enumerator();
  if (!en) { emitError("Windows audio is not available (could not create the device enumerator)."); return; }
  std::string out = "{\"event\":\"devices\"";
  for (int flow = 0; flow < 2; flow++) {
    const EDataFlow df = flow ? eRender : eCapture;
    std::string defId;
    IMMDevice* def = nullptr;
    if (SUCCEEDED(en->GetDefaultAudioEndpoint(df, eConsole, &def))) { LPWSTR id; if (SUCCEEDED(def->GetId(&id))) { defId = utf8(id); CoTaskMemFree(id); } def->Release(); }
    out += flow ? ",\"outputs\":[" : ",\"inputs\":[";
    IMMDeviceCollection* coll = nullptr; UINT count = 0;
    if (SUCCEEDED(en->EnumAudioEndpoints(df, DEVICE_STATE_ACTIVE, &coll))) coll->GetCount(&count);
    for (UINT i = 0; i < count; i++) {
      IMMDevice* d = nullptr; if (FAILED(coll->Item(i, &d))) continue;
      LPWSTR wid = nullptr; d->GetId(&wid); const std::string id = utf8(wid); CoTaskMemFree(wid);
      int rate = 0, ch = 0; double sharedMin = 0, sharedDef = 0, exclMin = 0;
      IAudioClient* ac = nullptr;
      if (SUCCEEDED(d->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, (void**)&ac))) {
        WAVEFORMATEX* mix = nullptr;
        if (SUCCEEDED(ac->GetMixFormat(&mix))) {
          rate = (int)mix->nSamplesPerSec; ch = mix->nChannels;
          IAudioClient3* ac3 = nullptr;
          if (SUCCEEDED(ac->QueryInterface(__uuidof(IAudioClient3), (void**)&ac3))) {
            UINT32 defP, fund, minP, maxP;
            if (SUCCEEDED(ac3->GetSharedModeEnginePeriod(mix, &defP, &fund, &minP, &maxP))) { sharedMin = minP; sharedDef = defP; }
            ac3->Release();
          }
          REFERENCE_TIME dp = 0, mp = 0;
          if (SUCCEEDED(ac->GetDevicePeriod(&dp, &mp))) { exclMin = mp / 1e7 * rate; if (!sharedDef) sharedDef = dp / 1e7 * rate; }
          CoTaskMemFree(mix);
        }
        ac->Release();
      }
      if (i) out += ",";
      out += "{\"id\":" + jstr(id) + ",\"name\":" + jstr(friendlyName(d)) + ",\"default\":" + (id == defId ? "true" : "false") +
             ",\"rate\":" + std::to_string(rate) + ",\"channels\":" + std::to_string(ch) + ",\"sharedMinFrames\":" + num(sharedMin, 0) +
             ",\"sharedDefaultFrames\":" + num(sharedDef, 0) + ",\"exclusiveMinFrames\":" + num(exclMin, 0) + "}";
      d->Release();
    }
    rel(coll);
    out += "]";
  }
  out += "}";
  en->Release();
  emit(out);
}

static HRESULT getDevice(IMMDeviceEnumerator* en, const std::string& id, bool capture, IMMDevice** out) {
  if (id == "default") return en->GetDefaultAudioEndpoint(capture ? eCapture : eRender, eConsole, out);
  return en->GetDevice(wide(id).c_str(), out);
}

// Opens one stream. mode: "lowlat" (IAudioClient3 small shared periods), "exclusive", "shared".
static HRESULT openStream(Stream& s, IMMDeviceEnumerator* en, const std::string& id, bool capture, const std::string& mode, UINT32 reqFrames, int wantRate) {
  HRESULT hr = getDevice(en, id, capture, &s.dev);
  if (FAILED(hr)) return hr;
  s.name = friendlyName(s.dev);
  hr = s.dev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, (void**)&s.ac);
  if (FAILED(hr)) return hr;
  WAVEFORMATEX* mix = nullptr;
  hr = s.ac->GetMixFormat(&mix);
  if (FAILED(hr)) return hr;
  bool done = false;
  if (mode == "exclusive") {
    REFERENCE_TIME defP = 0, minP = 0;
    s.ac->GetDevicePeriod(&defP, &minP);
    const int rates[3] = {wantRate ? wantRate : (int)mix->nSamplesPerSec, (int)mix->nSamplesPerSec, 48000};
    struct { bool fl; int cont, valid; } kinds[4] = {{true, 32, 32}, {false, 32, 24}, {false, 24, 24}, {false, 16, 16}};
    const int chans[3] = {mix->nChannels, 2, 1};
    WAVEFORMATEXTENSIBLE chosen = {}; bool found = false;
    for (int r : rates) for (auto& k : kinds) for (int c : chans) {
      if (found) break;
      WAVEFORMATEXTENSIBLE x = makeFmt(k.fl, k.cont, k.valid, c, r);
      if (s.ac->IsFormatSupported(AUDCLNT_SHAREMODE_EXCLUSIVE, (WAVEFORMATEX*)&x, nullptr) == S_OK) { chosen = x; found = true; }
    }
    if (!found) { CoTaskMemFree(mix); return AUDCLNT_E_UNSUPPORTED_FORMAT; }
    REFERENCE_TIME per = reqFrames ? (REFERENCE_TIME)(1e7 * reqFrames / chosen.Format.nSamplesPerSec + 0.5) : minP;
    if (per < minP) per = minP;
    hr = s.ac->Initialize(AUDCLNT_SHAREMODE_EXCLUSIVE, AUDCLNT_STREAMFLAGS_EVENTCALLBACK, per, per, (WAVEFORMATEX*)&chosen, nullptr);
    if (hr == AUDCLNT_E_BUFFER_SIZE_NOT_ALIGNED) { // the documented re-try with an aligned size
      UINT32 frames = 0; s.ac->GetBufferSize(&frames); rel(s.ac);
      hr = s.dev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, (void**)&s.ac);
      if (SUCCEEDED(hr)) { per = (REFERENCE_TIME)(1e7 * frames / chosen.Format.nSamplesPerSec + 0.5); hr = s.ac->Initialize(AUDCLNT_SHAREMODE_EXCLUSIVE, AUDCLNT_STREAMFLAGS_EVENTCALLBACK, per, per, (WAVEFORMATEX*)&chosen, nullptr); }
    }
    if (FAILED(hr)) { CoTaskMemFree(mix); return hr; }
    s.fmt = describe((WAVEFORMATEX*)&chosen); s.exclusive = true; s.modeUsed = "exclusive"; done = true;
  }
  if (!done && mode == "lowlat") {
    IAudioClient3* ac3 = nullptr;
    if (SUCCEEDED(s.ac->QueryInterface(__uuidof(IAudioClient3), (void**)&ac3))) {
      UINT32 defP, fund, minP, maxP;
      if (SUCCEEDED(ac3->GetSharedModeEnginePeriod(mix, &defP, &fund, &minP, &maxP))) {
        UINT32 per = minP;
        if (reqFrames > minP) { per = std::min(maxP, ((reqFrames + fund - 1) / fund) * fund); }
        if (SUCCEEDED(ac3->InitializeSharedAudioStream(AUDCLNT_STREAMFLAGS_EVENTCALLBACK, per, mix, nullptr))) {
          s.fmt = describe(mix); s.modeUsed = per < defP ? "lowlat" : "shared"; s.periodFrames = per; done = true;
        }
      }
      ac3->Release();
    }
    if (!done) { rel(s.ac); hr = s.dev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, (void**)&s.ac); if (FAILED(hr)) { CoTaskMemFree(mix); return hr; } }
  }
  if (!done) { // standard shared mode (10 ms engine period), always available
    hr = s.ac->Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_EVENTCALLBACK, 0, 0, mix, nullptr);
    if (FAILED(hr)) { CoTaskMemFree(mix); return hr; }
    s.fmt = describe(mix); s.modeUsed = "shared";
  }
  CoTaskMemFree(mix);
  s.ev = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  if (FAILED(hr = s.ac->SetEventHandle(s.ev))) return hr;
  s.ac->GetBufferSize(&s.bufFrames);
  if (!s.periodFrames) {
    REFERENCE_TIME dp = 0, mp = 0; s.ac->GetDevicePeriod(&dp, &mp);
    s.periodFrames = s.exclusive ? s.bufFrames : (UINT32)(dp / 1e7 * s.fmt.rate + 0.5);
  }
  REFERENCE_TIME lat = 0; s.ac->GetStreamLatency(&lat); s.latencyMs = lat / 1e4;
  if (capture) hr = s.ac->GetService(__uuidof(IAudioCaptureClient), (void**)&s.cc);
  else { hr = s.ac->GetService(__uuidof(IAudioRenderClient), (void**)&s.rc); if (SUCCEEDED(hr)) s.ac->GetService(__uuidof(IAudioClock), (void**)&s.clock); }
  return hr;
}

// ---------- the audio thread ----------
struct Engine {
  Stream in, out;
  std::thread th;
  std::atomic<bool> running{false}, lost{false};
  std::string lostWhich;
  vox::Processor dsp;
  vox::Params local;
  unsigned seenSeq = 0;
  // capture ring (mono, capture rate) and the resampler/drift control that feeds the output clock
  std::vector<float> ring = std::vector<float>(1 << 16);
  uint64_t rw = 0; double rpos = 0; double target = 256, adj = 0; bool primed = false;
  // stats (written by the audio thread, read by the control thread)
  std::atomic<float> inPeak{0}, outPeak{0};
  std::atomic<bool> gate{false};
  std::atomic<long> underruns{0}, drops{0}, discont{0}, starved{0};
  std::atomic<float> loadAvg{0}, loadMax{0};
  std::atomic<double> targetMs{0};
  // Shared mode: how much audio to keep queued in the output buffer. Filling the whole WASAPI buffer on every
  // event would add its full length as delay (with IAudioClient3 it can be many periods), so the queue is held
  // at two periods and only grows by a period when the output actually runs dry.
  UINT32 outQueue = 0;
  // Measured voice path: when each captured sample was recorded (capture clock) and when it plays (output clock),
  // both in QPC time. capIdx/capQpc remember where each capture packet starts in the ring.
  // capDel is when VoxLab received the packet (QPC, 100 ns); capQpc is the driver's timestamp of its first sample.
  uint64_t capIdx[256] = {}; double capQpc[256] = {}, capDel[256] = {}; UINT32 capN[256] = {}; unsigned capHead = 0;
  UINT64 clockFreq = 0; double vpEma = 0, vpDevEma = 0; std::atomic<double> voicePathMs{0}, deviceVoicePathMs{0};
  std::atomic<double> outQueueMs{0};
  std::atomic<double> pitchMs{0}; // pitch shifter's average delay (0 when not shifting)
  // round-trip measurement
  std::atomic<int> measureRuns{0};
  int mPhase = 0; uint64_t mClickFrame = 0; double mTClick = 0, mFloorSum = 0; long mFloorN = 0; int mClickPos = -1; int mWait = 0;
  // Two timings per click: "results" is the software round trip (handed to the output buffer -> read back from the
  // capture buffer), which includes every buffer the voice waits in; "hwResults" uses the device clocks and covers
  // only the path between the devices (converters + air, or the virtual cable).
  double mTWrite = 0;
  std::mutex resMx; std::vector<double> results, hwResults; std::atomic<bool> measureDone{false}; std::atomic<int> measureFailed{0};
  uint64_t renderFrames = 0;
  double qpcFreq = 1;

  float popRing(double step) {
    const uint64_t i = (uint64_t)rpos;
    if (rw < i + 2) return 0; // not enough input yet
    const float fr = (float)(rpos - i);
    const float a = ring[i & 0xFFFF], b = ring[(i + 1) & 0xFFFF];
    rpos += step;
    return a + (b - a) * fr;
  }

  bool drainCapture() {
    UINT32 packet = 0;
    HRESULT hr = in.cc->GetNextPacketSize(&packet);
    while (SUCCEEDED(hr) && packet) {
      BYTE* data; UINT32 frames; DWORD flags; UINT64 devPos, qpc;
      hr = in.cc->GetBuffer(&data, &frames, &flags, &devPos, &qpc);
      if (FAILED(hr)) break;
      LARGE_INTEGER nowQ; QueryPerformanceCounter(&nowQ);
      const double now100 = nowQ.QuadPart * 1e7 / qpcFreq;
      if (flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY) discont++;
      { const unsigned j = capHead & 255; capIdx[j] = rw; capN[j] = frames; capDel[j] = now100; capQpc[j] = (!(flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) && qpc) ? (double)qpc : 0; capHead++; }
      const int bpf = in.fmt.ch * in.fmt.container / 8, bps = in.fmt.container / 8;
      for (UINT32 i = 0; i < frames; i++) {
        float x = 0;
        if (!(flags & AUDCLNT_BUFFERFLAGS_SILENT)) { for (int c = 0; c < in.fmt.ch; c++) x += readSample(data + i * bpf + c * bps, in.fmt); x /= in.fmt.ch; }
        ring[rw & 0xFFFF] = x; rw++;
        if (mPhase == 1) { mFloorSum += std::fabs(x); mFloorN++; }
        else if (mPhase == 3) {
          const double t = qpc + i * 1e7 / in.fmt.rate;
          const double floor = mFloorN ? mFloorSum / mFloorN : 0;
          if (t > mTClick && std::fabs(x) > std::max(0.02, floor * 10)) {
            { std::lock_guard<std::mutex> lk(resMx); results.push_back((now100 - mTWrite) / 1e4); hwResults.push_back((t - mTClick) / 1e4); }
            mPhase = 4; mWait = 0;
          }
        }
      }
      in.cc->ReleaseBuffer(frames);
      hr = in.cc->GetNextPacketSize(&packet);
    }
    if (hr == AUDCLNT_E_DEVICE_INVALIDATED) { lostWhich = "input"; return false; }
    // keep the ring from growing without bound if output stalls
    if (rw > (uint64_t)rpos + 60000) { rpos = (double)(rw - (uint64_t)target); drops++; }
    return true;
  }

  bool render(UINT32 frames, UINT32 pad) {
    BYTE* data = nullptr;
    HRESULT hr = out.rc->GetBuffer(frames, &data);
    if (hr == AUDCLNT_E_DEVICE_INVALIDATED) { lostWhich = "output"; return false; }
    if (FAILED(hr)) return true;
    LARGE_INTEGER t0; QueryPerformanceCounter(&t0);
    // latest parameters (never waits)
    if (gParamSeq.load(std::memory_order_acquire) != seenSeq && gParamMx.try_lock()) { local = gParams; seenSeq = gParamSeq.load(); gParamMx.unlock(); dsp.update(local); }
    // drift / rate control: keep the input backlog near the target
    const double baseStep = (double)in.fmt.rate / out.fmt.rate;
    const double fill = (double)rw - rpos;
    if (!primed) { if (fill >= target) primed = true; }
    double step = baseStep;
    if (primed) measureVoicePath(t0.QuadPart * 1e7 / qpcFreq, pad);
    if (primed) {
      const double err = (fill - target) / target;
      adj = adj * 0.98 + vox::clampf((float)(err * 0.002), -0.004f, 0.004f) * 0.02;
      step = baseStep * (1.0 + adj);
      if (fill < frames * baseStep + 2) { underruns++; if (target < in.periodFrames * 4 + 512) target += 16; } // grow the safety margin
      if (fill > target * 4 + 1024) { rpos = rw - target; drops++; }
    }
    float mono[512], st[1024];
    const int bpf = out.fmt.ch * out.fmt.container / 8, bps = out.fmt.container / 8;
    float ip = 0, op = 0;
    for (UINT32 off = 0; off < frames;) {
      const int n = (int)std::min<UINT32>(512, frames - off);
      for (int i = 0; i < n; i++) mono[i] = primed ? popRing(step) : 0.0f;
      ip = std::max(ip, dsp.process(mono, st, n));
      op = std::max(op, dsp.lastOutPeak);
      if (mPhase) for (int i = 0; i < 2 * n; i++) st[i] = 0; // quiet during a measurement
      if (mPhase == 2 && mClickPos < 0) { // write the click at the start of this chunk
        mClickPos = (int)off; mClickFrame = renderFrames + off; mTWrite = t0.QuadPart * 1e7 / qpcFreq;
        const int len = (int)(out.fmt.rate * 0.004);
        for (int i = 0; i < std::min(n, len); i++) { const float v = 0.9f * std::sin(2 * vox::kPi * 2000 * i / out.fmt.rate) * std::sin(vox::kPi * i / len); st[2 * i] = st[2 * i + 1] = v; }
      }
      for (int i = 0; i < n; i++) {
        BYTE* f = data + (off + i) * bpf;
        if (out.fmt.ch == 1) writeSample(f, out.fmt, 0.5f * (st[2 * i] + st[2 * i + 1]));
        else { writeSample(f, out.fmt, st[2 * i]); writeSample(f + bps, out.fmt, st[2 * i + 1]); for (int c = 2; c < out.fmt.ch; c++) writeSample(f + c * bps, out.fmt, 0); }
      }
      off += n;
    }
    out.rc->ReleaseBuffer(frames, 0);
    renderFrames += frames;
    if (mPhase == 2 && mClickPos >= 0) { // when will the click actually play? (device clock -> QPC time)
      UINT64 pos = 0, qpcPos = 0, freq = 1;
      out.clock->GetFrequency(&freq);
      if (SUCCEEDED(out.clock->GetPosition(&pos, &qpcPos))) {
        const double posFrames = (double)pos * out.fmt.rate / freq;
        mTClick = qpcPos + (mClickFrame - posFrames) * 1e7 / out.fmt.rate;
        mPhase = 3; mWait = 0;
      } else { mPhase = 4; mWait = 0; measureFailed++; }
    }
    LARGE_INTEGER t1; QueryPerformanceCounter(&t1);
    const double used = (t1.QuadPart - t0.QuadPart) / qpcFreq, avail = (double)frames / out.fmt.rate;
    const float load = (float)(used / avail * 100);
    loadAvg.store(loadAvg.load() * 0.95f + load * 0.05f);
    if (load > loadMax.load()) loadMax.store(load);
    if (ip > inPeak.load()) inPeak.store(ip);
    if (op > outPeak.load()) outPeak.store(op);
    gate.store(dsp.gateOpen);
    targetMs.store(target / in.fmt.rate * 1000);
    pitchMs.store(dsp.pitchDelayMs());
    return true;
  }

  // Voice path for the first sample about to be rendered, in two ways:
  //  - PC clock (main value, driver-independent): the sample is assumed recorded just before VoxLab received its
  //    packet (so its age is a lower bound by the driver's own capture buffering), and it plays after the audio
  //    already queued ahead of it: exclusive mode, the buffer playing now (one period); shared mode, the queued
  //    frames plus one period of Windows' audio engine.
  //  - device clocks (secondary): the driver's capture timestamp to the output clock's play time. Some drivers,
  //    virtual ones especially, report these loosely.
  // Both exclude the pitch shifter, which reports separately.
  void measureVoicePath(double now100, UINT32 pad) {
    const uint64_t idx = (uint64_t)rpos;
    int j = -1;
    for (unsigned k = 0; k < 256 && k < capHead; k++) { const unsigned c = (capHead - 1 - k) & 255; if (capIdx[c] <= idx) { j = (int)c; break; } }
    if (j < 0) return;
    const double tRec = capDel[j] - ((double)capIdx[j] + capN[j] - rpos) * 1e7 / in.fmt.rate;
    const double outWait = out.exclusive ? (double)out.periodFrames / out.fmt.rate : (double)(pad + out.periodFrames) / out.fmt.rate;
    const double ms = (now100 - tRec) / 1e4 + outWait * 1000;
    if (ms > 0 && ms < 1000) { vpEma = vpEma ? vpEma + (ms - vpEma) * 0.02 : ms; voicePathMs.store(vpEma); }
    UINT64 pos = 0, qpcPos = 0;
    if (!capQpc[j] || !out.clock || !clockFreq || FAILED(out.clock->GetPosition(&pos, &qpcPos)) || !qpcPos) return;
    const double tCap = capQpc[j] + (rpos - (double)capIdx[j]) * 1e7 / in.fmt.rate;
    const double tPlay = (double)qpcPos + ((double)renderFrames - (double)pos * out.fmt.rate / clockFreq) * 1e7 / out.fmt.rate;
    const double dms = (tPlay - tCap) / 1e4;
    if (dms > 0 && dms < 1000) { vpDevEma = vpDevEma ? vpDevEma + (dms - vpDevEma) * 0.02 : dms; deviceVoicePathMs.store(vpDevEma); }
  }

  // measurement sequencing, advanced once per render period
  void stepMeasure() {
    if (mPhase == 0 && measureRuns.load() > 0) { mPhase = 1; mFloorSum = 0; mFloorN = 0; mWait = 0; mClickPos = -1; }
    else if (mPhase == 1 && ++mWait * (double)out.periodFrames / out.fmt.rate > 0.12) { mPhase = 2; mClickPos = -1; }
    else if (mPhase == 3 && ++mWait * (double)out.periodFrames / out.fmt.rate > 0.6) { mPhase = 4; mWait = 0; measureFailed++; }
    else if (mPhase == 4 && ++mWait * (double)out.periodFrames / out.fmt.rate > 0.15) { mPhase = 0; if (--measureRuns <= 0) measureDone = true; }
  }

  void loop() {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    DWORD task = 0;
    HANDLE av = AvSetMmThreadCharacteristicsW(L"Pro Audio", &task);
    if (av) AvSetMmThreadPriority(av, AVRT_PRIORITY_CRITICAL);
    LARGE_INTEGER f; QueryPerformanceFrequency(&f); qpcFreq = (double)f.QuadPart;
    HANDLE evs[2] = {in.ev, out.ev};
    if (out.clock) out.clock->GetFrequency(&clockFreq);
    in.ac->Start(); out.ac->Start();
    while (running.load()) {
      const DWORD r = WaitForMultipleObjects(2, evs, FALSE, 500);
      if (r == WAIT_TIMEOUT) continue;
      if (!drainCapture()) { lost = true; break; }
      const bool renderDue = r == WAIT_OBJECT_0 + 1 || WaitForSingleObject(out.ev, 0) == WAIT_OBJECT_0;
      if (!renderDue) continue;
      UINT32 frames, pad = 0;
      if (out.exclusive) frames = out.bufFrames;
      else {
        HRESULT hr = out.ac->GetCurrentPadding(&pad);
        if (hr == AUDCLNT_E_DEVICE_INVALIDATED) { lostWhich = "output"; lost = true; break; }
        const bool settled = renderFrames > (uint64_t)out.fmt.rate / 4; // ignore the empty buffer at start-up
        if (pad == 0 && settled) { starved++; outQueue = std::min(out.bufFrames, outQueue + (UINT32)(out.fmt.rate / 1000)); } // ran dry: 1 ms more
        frames = pad < outQueue ? std::min(out.bufFrames - pad, outQueue - pad) : 0;
        outQueueMs.store(1000.0 * outQueue / out.fmt.rate);
        if (!frames) continue;
      }
      if (!render(frames, out.exclusive ? 0 : pad)) { lost = true; break; }
      stepMeasure();
    }
    in.ac->Stop(); out.ac->Stop();
    if (av) AvRevertMmThreadCharacteristics(av);
    CoUninitialize();
  }
};

static Engine* gEngine = nullptr;

static void stopEngine(bool announce = true) {
  if (!gEngine) return;
  gEngine->running = false;
  if (gEngine->th.joinable()) gEngine->th.join();
  gEngine->in.close(); gEngine->out.close();
  delete gEngine; gEngine = nullptr;
  if (announce) emit("{\"event\":\"stopped\"}");
}

static void startEngine(const std::vector<std::string>& a) {
  if (a.size() < 5) { emitError("start needs: input output mode period"); return; }
  stopEngine(false);
  const std::string inId = a[1], outId = a[2], mode = a[3];
  const UINT32 period = (UINT32)std::max(0, std::min(4096, std::atoi(a[4].c_str())));
  IMMDeviceEnumerator* en = enumerator();
  if (!en) { emitError("Windows audio is not available."); return; }
  auto* e = new Engine();
  HRESULT hr = openStream(e->out, en, outId, false, mode, period, 0);
  if (FAILED(hr)) { emitError("Output: " + hrText(hr)); e->out.close(); delete e; en->Release(); return; }
  hr = openStream(e->in, en, inId, true, mode, period, e->out.fmt.rate);
  en->Release();
  if (FAILED(hr)) { emitError("Microphone: " + hrText(hr)); e->in.close(); e->out.close(); delete e; return; }
  e->dsp.prepare((float)e->out.fmt.rate);
  { std::lock_guard<std::mutex> lk(gParamMx); e->local = gParams; e->seenSeq = gParamSeq.load(); }
  e->dsp.update(e->local, true);
  // Input arrives in mic-period chunks and leaves in output-period chunks, so the backlog swings by one mic
  // period. Its average must cover half that swing plus one output period, plus a little jitter; the target
  // grows by itself (render()) if the input ever runs dry.
  e->target = e->in.periodFrames / 2.0 + e->out.periodFrames * (double)e->in.fmt.rate / e->out.fmt.rate + 16;
  // shared mode: one period plus 1 ms queued (grows by 1 ms each time the output actually runs dry)
  e->outQueue = e->out.exclusive ? e->out.bufFrames : std::min(e->out.bufFrames, e->out.periodFrames + (UINT32)(e->out.fmt.rate / 1000));
  e->outQueueMs = 1000.0 * e->outQueue / e->out.fmt.rate;
  e->running = true;
  gEngine = e;
  e->th = std::thread([e] { e->loop(); });
  auto ms = [](UINT32 fr, int rate) { return num(1000.0 * fr / rate); };
  emit("{\"event\":\"started\",\"rate\":" + std::to_string(e->out.fmt.rate) +
       ",\"input\":{\"name\":" + jstr(e->in.name) + ",\"mode\":" + jstr(e->in.modeUsed) + ",\"rate\":" + std::to_string(e->in.fmt.rate) + ",\"channels\":" + std::to_string(e->in.fmt.ch) +
       ",\"bits\":" + std::to_string(e->in.fmt.bits) + ",\"float\":" + (e->in.fmt.isFloat ? "true" : "false") + ",\"periodFrames\":" + std::to_string(e->in.periodFrames) +
       ",\"periodMs\":" + ms(e->in.periodFrames, e->in.fmt.rate) + ",\"bufferFrames\":" + std::to_string(e->in.bufFrames) + ",\"streamLatencyMs\":" + num(e->in.latencyMs) + "}" +
       ",\"output\":{\"name\":" + jstr(e->out.name) + ",\"mode\":" + jstr(e->out.modeUsed) + ",\"rate\":" + std::to_string(e->out.fmt.rate) + ",\"channels\":" + std::to_string(e->out.fmt.ch) +
       ",\"bits\":" + std::to_string(e->out.fmt.bits) + ",\"float\":" + (e->out.fmt.isFloat ? "true" : "false") + ",\"periodFrames\":" + std::to_string(e->out.periodFrames) +
       ",\"periodMs\":" + ms(e->out.periodFrames, e->out.fmt.rate) + ",\"bufferFrames\":" + std::to_string(e->out.bufFrames) + ",\"streamLatencyMs\":" + num(e->out.latencyMs) + "}" +
       ",\"pitchXfadeMs\":" + num(e->local.pitchXfadeMs) + "}");
}
#endif  // _WIN32

// ---------- control loop ----------
static std::mutex gQMx;
static std::condition_variable gQCv;
static std::deque<std::string> gQ;
static bool gEof = false;

static void handle(const std::string& line) {
  const auto a = split(line);
  if (a.empty()) return;
  const std::string& c = a[0];
  if (c == "set") {
    std::lock_guard<std::mutex> lk(gParamMx);
    for (size_t i = 1; i + 1 < a.size(); i += 2) if (!setParam(gParams, a[i], a[i + 1])) { emitError("Unknown or invalid setting: " + a[i]); }
    gParamSeq.fetch_add(1, std::memory_order_release);
    return;
  }
#ifdef _WIN32
  if (c == "devices") { listDevices(); return; }
  if (c == "start") { startEngine(a); return; }
  if (c == "stop") { stopEngine(); return; }
  if (c == "measure") {
    if (!gEngine) { emitError("Start the native engine first."); return; }
    { std::lock_guard<std::mutex> lk(gEngine->resMx); gEngine->results.clear(); gEngine->hwResults.clear(); }
    gEngine->measureFailed = 0; gEngine->measureDone = false;
    gEngine->measureRuns = a.size() > 1 ? std::max(1, std::min(20, std::atoi(a[1].c_str()))) : 5;
    return;
  }
#else
  if (c == "devices") { emit("{\"event\":\"devices\",\"inputs\":[],\"outputs\":[],\"note\":\"The native engine needs Windows.\"}"); return; }
  if (c == "start" || c == "measure") { emitError("The native engine needs Windows."); return; }
  if (c == "stop") { emit("{\"event\":\"stopped\"}"); return; }
#endif
  if (c == "ping") { emit(std::string("{\"event\":\"pong\",\"version\":\"") + kVersion + "\"}"); return; }
  emitError("Unknown command: " + c);
}

int main(int argc, char** argv) {
  if (argc > 1 && std::string(argv[1]) == "--process") return offlineProcess(argc, argv);
  if (argc > 1 && std::string(argv[1]) == "--bench") return offlineBench(argc, argv);
#ifdef _WIN32
  _setmode(_fileno(stdout), _O_BINARY);
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
#endif
  emit(std::string("{\"event\":\"ready\",\"version\":\"") + kVersion + "\"}");
  std::thread reader([] {
    std::string line;
    while (std::getline(std::cin, line)) {
      if (!line.empty() && line.back() == '\r') line.pop_back();
      if (line.size() > 4096) continue;
      std::lock_guard<std::mutex> lk(gQMx); gQ.push_back(line); gQCv.notify_one();
    }
    std::lock_guard<std::mutex> lk(gQMx); gEof = true; gQCv.notify_one();
  });
  reader.detach();
  [[maybe_unused]] auto lastStats = std::chrono::steady_clock::now();
  for (;;) {
    std::deque<std::string> work;
    {
      std::unique_lock<std::mutex> lk(gQMx);
      gQCv.wait_for(lk, std::chrono::milliseconds(33), [] { return !gQ.empty() || gEof; });
      work.swap(gQ);
      if (gEof && work.empty()) break;
    }
    bool quit = false;
    for (auto& l : work) { if (l == "quit") { quit = true; break; } handle(l); }
    if (quit) break;
#ifdef _WIN32
    if (gEngine) {
      Engine* e = gEngine;
      if (e->lost.load()) { const std::string w = e->lostWhich.empty() ? "device" : e->lostWhich; stopEngine(false); emit("{\"event\":\"lost\",\"which\":" + jstr(w) + "}"); continue; }
      const float ip = e->inPeak.exchange(0), op = e->outPeak.exchange(0);
      emit("{\"event\":\"levels\",\"in\":" + num(vox::linToDb(ip), 1) + ",\"out\":" + num(vox::linToDb(op), 1) + ",\"clipIn\":" + (ip >= 0.99f ? "true" : "false") +
           ",\"clipOut\":" + (op >= 0.99f ? "true" : "false") + ",\"gate\":" + (e->gate.load() ? "true" : "false") + "}");
      if (e->measureDone.exchange(false)) {
        std::vector<double> r, hw; { std::lock_guard<std::mutex> lk(e->resMx); r = e->results; hw = e->hwResults; }
        if (r.empty()) emit("{\"event\":\"measured\",\"ok\":false,\"message\":\"The clicks were not heard. Hold the microphone near the speaker or use a loopback cable, and raise the volume.\"}");
        else {
          std::sort(r.begin(), r.end()); std::sort(hw.begin(), hw.end());
          emit("{\"event\":\"measured\",\"ok\":true,\"ms\":" + num(r[r.size() / 2]) + ",\"min\":" + num(r.front()) + ",\"max\":" + num(r.back()) +
               ",\"runs\":" + std::to_string(r.size()) + ",\"deviceMs\":" + num(hw[hw.size() / 2]) + "}");
        }
      }
      const auto now = std::chrono::steady_clock::now();
      if (now - lastStats > std::chrono::seconds(1)) {
        lastStats = now;
        emit("{\"event\":\"stats\",\"underruns\":" + std::to_string(e->underruns.load()) + ",\"drops\":" + std::to_string(e->drops.load()) +
             ",\"inputGlitches\":" + std::to_string(e->discont.load()) + ",\"outputStarved\":" + std::to_string(e->starved.load()) +
             ",\"loadAvg\":" + num(e->loadAvg.load()) + ",\"loadMax\":" + num(e->loadMax.exchange(0)) + ",\"bufferMs\":" + num(e->targetMs.load()) + ",\"outputQueueMs\":" + num(e->outQueueMs.load()) + ",\"pitchMs\":" + num(e->pitchMs.load()) + ",\"voicePathMs\":" + num(e->voicePathMs.load()) + ",\"deviceVoicePathMs\":" + num(e->deviceVoicePathMs.load()) + "}");
      }
    }
#endif
  }
#ifdef _WIN32
  stopEngine(false);
#endif
  // Exit without running stream destructors: the stdin reader thread may still be blocked inside a read
  // and holds the stream's lock, which a normal exit would wait on forever.
  std::fflush(stdout);
  std::_Exit(0);
}
