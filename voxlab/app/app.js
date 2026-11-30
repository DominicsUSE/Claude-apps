// VoxLab app core: state, actions, hotkeys, shell and the live update loop.
import { Engine, DEFAULT_VOICE, cloneVoice } from './engine.js';
import { LIBRARY, durationOf } from './synth.js';
import { BUILTIN_PRESETS } from './presets.js';
import { loadState, saveState, blobs, recordings, uid } from './store.js';
import { vault } from './vault.js';
import { protectRec, dropRecCache } from './recs.js';
import { native } from './native.js';
export { native };
import { h, icon, btn, toast, closeMenu, modalOpen } from './ui.js';
import { VIEWS, renderCompact, startOnboarding } from './views.js';

export const CATEGORIES = ['Memes', 'Funny', 'Reactions', 'Gaming', 'Cartoon', 'Animals', 'Music', 'Notifications', 'Movie', 'Background', 'Custom'];
export const CAT_COLORS = {
  Memes: '#f43f5e', Funny: '#f97316', Reactions: '#eab308', Gaming: '#8b5cf6', Cartoon: '#ec4899', Animals: '#22c55e',
  Music: '#06b6d4', Notifications: '#3b82f6', Movie: '#ef4444', Background: '#14b8a6', Custom: '#64748b',
};
export const NAV = [
  ['home', 'Home', 'home'], ['changer', 'Voice Changer', 'mic'], ['studio', 'Voice Studio', 'sliders'], ['board', 'Soundboard', 'grid'],
  ['library', 'Sound Library', 'library'], ['recorder', 'Recorder', 'rec'], ['presets', 'Presets', 'layers'], ['profiles', 'Profiles', 'user'],
  ['privacy', 'Privacy & Security', 'shield'], ['settings', 'Settings', 'gear'],
];
export const HOTKEY_ACTIONS = [
  ['ptt', 'Push-to-talk (hold)'], ['mute', 'Mute / unmute microphone'], ['toggleChanger', 'Voice changer on / off'],
  ['toggleMic', 'Start / stop microphone'], ['stopAll', 'Stop all sounds'], ['nextPreset', 'Next voice preset'],
  ['prevPreset', 'Previous voice preset'], ['nextPage', 'Next soundboard page'], ['prevPage', 'Previous soundboard page'],
  ['random', 'Play a random sound'], ['compact', 'Quick access mode'],
];
export const WIDGETS = [
  ['live', 'Live voice'], ['presets', 'Quick voices'], ['sounds', 'Favorite sounds'], ['recent', 'Recently played'],
  ['devices', 'Audio devices'], ['profiles', 'Audio profiles'], ['recorder', 'Quick recorder'],
];

export const desktop = window.voxlab || null; // provided by the desktop app (Electron preload)

function soundFromLibrary(key, extra = {}) {
  const lib = LIBRARY.find((l) => l.key === key);
  return {
    id: uid(), name: lib.name, icon: lib.icon, color: CAT_COLORS[lib.category] || '#64748b', category: lib.category, tags: [...lib.tags],
    desc: lib.desc, volume: 1, loop: !!lib.loop, delay: 0, mode: 'overlap', favorite: false, hotkey: '', image: '',
    source: { type: 'synth', key }, duration: durationOf(key), size: 0, format: 'Generated', plays: 0, lastPlayed: 0, trimStart: 0, trimEnd: 0, ...extra,
  };
}
export { soundFromLibrary };

export function defaultState() {
  const sounds = {};
  const page = (id, name, keys) => ({
    id, name, size: 'm',
    sounds: keys.map(([k, hk], i) => { const s = soundFromLibrary(k, { hotkey: hk || '', favorite: id === 'main' && i < 6 }); sounds[s.id] = s; return s.id; }),
  });
  const pages = [
    page('main', 'Main', [['airhorn', 'num1'], ['rimshot', 'num2'], ['sadtrombone', 'num3'], ['buzzer', 'num4'], ['ding', 'num5'], ['applause', 'num6'], ['drumroll', 'num7'], ['sting', 'num8'], ['crickets', 'num9'], ['scratch'], ['tada'], ['boing']]),
    page('gaming', 'Gaming', [['laser'], ['coin'], ['powerup'], ['gameover'], ['victory'], ['explosion'], ['whoosh'], ['siren']]),
  ];
  return {
    version: 1, onboarded: false, view: 'home',
    settings: {
      theme: 'dark', accent: '#7c6cf2', contrast: false, scale: 1, motion: true, buttons: 'rounded', mode: 'beginner', latency: 'low',
      globalHotkeys: true, micOnLaunch: false, newSoundMode: 'overlap', recQuality: 128000, recSource: 'voice', latencyMs: 20, buffer: 'auto', engine: 'web', nativeMode: 'lowlat', nativePeriod: 0,
      allowLinks: true, protectNewRecs: false,
      panel: { pads: 'favorites', page: 'main', count: 12, showPreset: true, showMaster: true, noFocus: false, opacity: 1 },
      widgets: WIDGETS.map(([id]) => ({ id, on: true, wide: id === 'live' })),
    },
    devices: { input: 'default', output: 'default', monitor: 'default', nativeIn: 'default', nativeOut: 'default' },
    audio: { changerOn: true, intensity: 1, mode: 'open', vadDb: -45, noiseReduction: true, monitor: false, monitorVol: 0.8, boardVol: 0.8, boardMonitor: true, inputVol: 1, master: 1, limiter: true, monitorAll: false, limitDb: -3, limitRelease: 0.08, pitchWindow: 'balanced', maxVoices: 32, maxPerSound: 4, browserNS: true, echoCancel: false, autoGain: false },
    activePreset: 'natural', voice: cloneVoice({ ...DEFAULT_VOICE, ...BUILTIN_PRESETS[0].v }), edited: false,
    presets: [], presetFolders: ['My voices'], favPresets: ['deep', 'robot', 'monster', 'chipmunk', 'radio', 'cave'], presetHotkeys: {}, recentPresets: [],
    sounds, pages, activePage: 'main', categories: [...CATEGORIES], sequences: [],
    hotkeys: { ptt: 'F8', mute: 'Ctrl+Shift+M', toggleChanger: 'Ctrl+Shift+V', toggleMic: '', stopAll: 'Ctrl+Shift+S', nextPreset: 'Ctrl+Shift+Right', prevPreset: 'Ctrl+Shift+Left', nextPage: 'Ctrl+Shift+Down', prevPage: 'Ctrl+Shift+Up', random: 'Ctrl+Shift+R', compact: 'Ctrl+Shift+Q' },
    profiles: [], recFolders: ['General'], abSlots: { A: null, B: null }, vault: null, vaultPresets: [],
  };
}

function migrate(s) {
  const d = defaultState();
  if (!s || s.version !== 1) return d;
  s.settings = { ...d.settings, ...s.settings, panel: { ...d.settings.panel, ...(s.settings?.panel || {}) } };
  s.audio = { ...d.audio, ...s.audio };
  s.devices = { ...d.devices, ...s.devices };
  s.hotkeys = { ...d.hotkeys, ...s.hotkeys };
  s.voice = cloneVoice(s.voice || {});
  for (const k of Object.keys(d)) if (s[k] === undefined) s[k] = d[k];
  // 3.0: Voice Effects and Favorites pages were merged into Voice Changer and Home
  if (s.view === 'effects') s.view = 'changer';
  if (s.view === 'favorites') s.view = 'home';
  if (s.settings.accent === '#8b5cf6') s.settings.accent = d.settings.accent; // old default, never chosen by the user
  if (!s.settings.bufferMigrated) {
    s.settings.buffer = { low: 'auto', balanced: 256, stable: 512, custom: 'custom' }[s.settings.latency] || 'auto';
    s.settings.bufferMigrated = true;
  }
  const known = new Set(s.settings.widgets.map((w) => w.id));
  for (const w of d.settings.widgets) if (!known.has(w.id)) s.settings.widgets.push(w);
  return s;
}

export const S = migrate(loadState());
export const E = new Engine();
export const UI = { banner: null, devices: { inputs: [], outputs: [] }, recStart: 0, recPausedFor: 0, recPauseAt: 0, globalFailed: [], capture: false, testClip: false, studioTab: null, boardEdit: false, search: '', filter: 'all', libCat: 'All', libTab: 'sounds', recFolder: 'All', presetFolder: 'All', dashEdit: false, info: null, blocked: 0, privatePresets: [], recCount: null };
export const save = () => saveState(S);

// ---------- presets ----------
export function allPresets() {
  return [
    ...BUILTIN_PRESETS.map((p) => ({ ...p, builtin: true, voice: cloneVoice({ ...DEFAULT_VOICE, ...p.v }) })),
    ...S.presets.map((p) => ({ ...p, voice: cloneVoice(p.voice) })),
    ...UI.privatePresets.map((p) => ({ ...p, private: true, voice: cloneVoice(p.voice) })),
  ];
}
export const presetById = (id) => allPresets().find((p) => p.id === id);

// ---------- actions ----------
export const act = {
  async startMic() {
    if (useNative()) return act.startNative();
    try {
      await E.startMic();
      await refreshDevices();
      setBanner(null);
    } catch (err) {
      const msg = err.name === 'NotAllowedError' ? 'Microphone access was blocked. Allow VoxLab to use the microphone in Windows Settings > Privacy & security > Microphone, then try again.'
        : err.name === 'NotFoundError' ? 'No microphone was found. Plug one in, then press Start mic again.'
        : err.name === 'NotReadableError' ? 'The microphone is busy or failed to start. Close other apps that use it exclusively, or pick another microphone.'
        : 'Could not start the microphone: ' + err.message;
      setBanner({ text: msg, kind: 'error', action: ['Troubleshoot', () => go('settings', 'troubleshoot')] });
    }
    refresh();
  },
  stopMic() {
    if (E.nativeRunning) { E.nativeRunning = false; native.stop(); E.emit('mic', false); }
    E.stopMic();
    refresh();
  },
  // Native engine: voxlab-audio.exe captures, processes and plays the voice itself (WASAPI).
  async startNative() {
    E.stopMic(true);
    if (!E.ctx) await E.init(bufferHint());
    try {
      await native.start(S.devices.nativeIn, S.devices.nativeOut, S.settings.nativeMode, S.settings.nativePeriod, S.voice, E.opts);
      E.nativeRunning = true;
      setBanner(null);
      E.emit('mic', true);
    } catch (err) {
      E.nativeRunning = false;
      setBanner({ text: 'The native engine could not start: ' + err.message, kind: 'error', action: ['Use the standard engine', () => act.setEngine('web')] });
    }
    refresh();
  },
  async setEngine(v) {
    const live = E.micOn;
    if (live) act.stopMic();
    S.settings.engine = v;
    save();
    if (v === 'native' && native.available && !native.devices.inputs.length) { try { await native.listDevices(); } catch (err) { toast(err.message, 'error'); } }
    if (live) await act.startMic();
    refresh();
  },
  // One click: native engine, exclusive mode, smallest periods the devices allow.
  async lowestLatency() {
    const wasLive = E.micOn;
    S.settings.engine = 'native'; S.settings.nativeMode = 'exclusive'; S.settings.nativePeriod = 0;
    save();
    if (E.micOn) act.stopMic();
    if (!native.devices.inputs.length) { try { await native.listDevices(); } catch { /* shown when starting */ } }
    if (wasLive) await act.startMic();
    toast('Lowest latency: native engine, exclusive mode, smallest periods. Other apps cannot use these devices while it runs.');
    refresh();
  },
  async setNativeOption(patch) {
    Object.assign(S.settings, patch.settings || {});
    Object.assign(S.devices, patch.devices || {});
    save();
    if (E.nativeRunning) { act.stopMic(); await act.startMic(); } else refresh();
  },
  toggleMic() { return E.micOn ? act.stopMic() : act.startMic(); },
  setAudio(patch, rerender = false) {
    Object.assign(S.audio, patch);
    E.setOpts(patch);
    save();
    if (patch.browserNS !== undefined || patch.echoCancel !== undefined || patch.autoGain !== undefined) { if (E.micOn) act.startMic(); }
    // the top bar only shows these; rebuilding it on every slider move made dragging stutter
    if (['changerOn', 'muted', 'mode'].some((k) => k in patch)) updateTop();
    if (rerender) refresh();
  },
  toggleChanger() { act.setAudio({ changerOn: !S.audio.changerOn }, true); toast(S.audio.changerOn ? 'Voice changer on' : 'Voice changer off (clean mic)'); },
  toggleMute() { act.setAudio({ muted: !E.opts.muted }, true); },
  setVoice(patch) {
    Object.assign(S.voice, patch);
    const was = S.edited;
    S.edited = true;
    E.applyVoice(S.voice);
    save();
    if (!was) updateTop(); // the "(edited)" label appears once, not on every slider move
  },
  applyPreset(id, quiet = false) {
    const p = presetById(id);
    if (!p) return;
    S.activePreset = id;
    S.voice = cloneVoice(p.voice);
    S.edited = false;
    S.recentPresets = [id, ...S.recentPresets.filter((x) => x !== id)].slice(0, 8);
    E.applyVoice(S.voice);
    save();
    if (!quiet) toast('Voice: ' + p.name);
    refresh();
  },
  cyclePreset(dir) {
    const list = allPresets(), i = list.findIndex((p) => p.id === S.activePreset);
    act.applyPreset(list[(i + dir + list.length) % list.length].id);
  },
  async previewPreset(id) {
    const p = presetById(id);
    if (!UI.testClip) { toast('Record a 4-second test line first, then you can preview any voice.'); go('changer'); return; }
    await E.previewVoice(p.voice);
  },
  async recordTestClip() {
    if (E.nativeRunning) { toast('Test-line previews use the standard engine. Switch engine in Settings > Audio engine to record one.'); return; }
    try {
      UI.recordingTest = true; refresh();
      await E.recordTestClip(4);
      UI.testClip = true;
      toast('Test line saved. Press Preview on any voice to hear it.');
    } catch (err) { toast('Could not record a test line: ' + err.message, 'error'); }
    UI.recordingTest = false;
    refresh();
  },
  async playSound(id, opts = {}) {
    const s = S.sounds[id];
    if (!s) return;
    try {
      if (!opts.preview) { s.plays = (s.plays || 0) + 1; s.lastPlayed = Date.now(); save(); }
      await E.play(s, opts);
    } catch (err) { toast(err.message || 'Could not play this sound.', 'error'); }
  },
  padPress(id, t0 = performance.now()) {
    const s = S.sounds[id];
    if (!s) return;
    const prog = E.progress(id);
    if (prog?.paused) return E.resumeSound(id);
    if (s.loop && E.isPlaying(id)) return E.stop(id); // looping sounds toggle
    act.playSound(id, { t0 });
  },
  stopAll() { E.stopAll(); },
  random() {
    const page = curPage();
    const ids = page?.sounds || [];
    if (!ids.length) return;
    act.playSound(ids[Math.floor(Math.random() * ids.length)]);
  },
  playSequence(id) {
    const q = S.sequences.find((x) => x.id === id);
    if (q) E.playSequence(q.steps, (sid) => S.sounds[sid]);
  },
  setPage(idOrDir) {
    if (typeof idOrDir === 'number') { const i = S.pages.findIndex((p) => p.id === S.activePage); S.activePage = S.pages[(i + idOrDir + S.pages.length) % S.pages.length].id; toast('Page: ' + curPage().name); }
    else S.activePage = idOrDir;
    save(); refresh();
    E.preload(curPage().sounds.map((sid) => S.sounds[sid]).filter(Boolean));
  },
  compact(on = !document.body.classList.contains('compact')) {
    document.body.classList.toggle('compact', on);
    const pn = S.settings.panel;
    desktop?.setCompact({ on, noFocus: pn.noFocus, opacity: pn.opacity });
    refresh();
  },
  applyProfile(id) {
    const p = S.profiles.find((x) => x.id === id);
    if (!p) return;
    const snap = p.snapshot;
    S.audio = { ...S.audio, ...snap.audio };
    E.setOpts(S.audio);
    S.voice = cloneVoice(snap.voice);
    S.activePreset = snap.activePreset;
    S.edited = !!snap.edited;
    E.applyVoice(S.voice);
    if (snap.activePage && S.pages.some((x) => x.id === snap.activePage)) S.activePage = snap.activePage;
    if (snap.devices) { S.devices = { ...S.devices, ...snap.devices }; E.setDevices(S.devices); }
    save(); toast('Profile: ' + p.name); refresh();
  },
  snapshot() {
    const { muted, pttHeld, ...audio } = { ...S.audio };
    return { audio, voice: cloneVoice(S.voice), activePreset: S.activePreset, edited: S.edited, activePage: S.activePage, devices: { ...S.devices } };
  },
  // Audio buffer: 'auto' lets Chromium pick its lowest stable size; a frame count asks for that size
  // (the audio system may round it up); 'custom' uses milliseconds. The real result is shown in Settings.
  async setBuffer(v) {
    if (E.recState !== 'idle') { toast('Stop the recording before changing the audio buffer.', 'error'); return; }
    S.settings.buffer = v; save();
    await E.init(bufferHint());
    toast('Audio buffer applied: ' + (E.latencyInfo()?.bufferFrames ?? '?') + ' frames reported by the audio system.');
    refresh();
  },
  async startRecording() {
    const src = S.settings.recSource;
    const needsMic = src === 'mic' || src === 'voice';
    if (needsMic && (E.nativeRunning || useNative())) { toast('With the native engine, record the soundboard here. To record your voice, switch to the standard engine (Settings > Audio engine).', 'error'); return; }
    UI.recProtect = !!(S.vault && S.settings.protectNewRecs);
    if (UI.recProtect) {
      const { ensureUnlocked } = await import('./privacy.js');
      if (!(await ensureUnlocked())) return toast('Recording not started: the vault must be unlocked to protect new recordings.');
    }
    if (!E.ctx) await E.init(bufferHint());
    if (needsMic && !E.micOn) await act.startMic();
    if (needsMic && !E.micOn) return;
    E.startRecording(src, S.settings.recQuality);
    UI.recStart = performance.now(); UI.recPausedFor = 0;
    refresh();
  },
  // Stops and saves. If the recording was meant to be protected, it is never saved unencrypted
  // without asking, even if the vault was locked while recording.
  async stopRecording(reason = '') {
    const src = S.settings.recSource;
    const blob = await E.stopRecording();
    UI.recStart = 0;
    if (!blob || !blob.size) { toast('Nothing was recorded.', 'error'); refresh(); return; }
    let duration = 0;
    try { duration = (await E.decode(blob)).duration; } catch {}
    const d = new Date();
    const rec = { id: uid(), name: 'Recording ' + d.toLocaleDateString() + ' ' + d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }), created: Date.now(), duration, size: blob.size, folder: UI.recFolder !== 'All' ? UI.recFolder : 'General', source: src, type: blob.type, blob };
    try {
      let protect = UI.recProtect;
      if (protect && !vault.unlocked) {
        const { ensureUnlocked } = await import('./privacy.js');
        const { confirmBox } = await import('./ui.js');
        if (!(await ensureUnlocked())) {
          protect = false;
          if (!(await confirmBox('Vault is locked', 'This recording was meant to be encrypted, but the vault is locked. Save it without encryption?', 'Save unencrypted'))) { toast('Recording discarded.'); refresh(); return; }
        }
      }
      if (protect) { await protectRec(rec); toast((reason ? reason + ' ' : '') + 'Saved and encrypted "' + rec.name + '"'); }
      else { await recordings.put(rec); toast((reason ? reason + ' ' : '') + 'Saved "' + rec.name + '"'); }
    } catch (err) {
      toast(/quota|space/i.test(err.message) ? 'Not enough disk space to save the recording. Free some space; the recording is kept until you close VoxLab.' : 'Could not save the recording: ' + err.message, 'error');
      UI.unsaved = rec;
    }
    dropRecCache(); refresh();
  },

};

export function bufferHint() {
  const b = S.settings.buffer;
  if (b === 'custom') return S.settings.latencyMs;
  if (typeof b === 'number') return (b / (E.ctx?.sampleRate || 48000)) * 1000;
  return 'low';
}
export const useNative = () => S.settings.engine === 'native' && native.available;
export const curPage = () => S.pages.find((p) => p.id === S.activePage) || S.pages[0];

// ---------- devices ----------
export async function refreshDevices() {
  try {
    const list = await navigator.mediaDevices.enumerateDevices();
    const name = (d, i, kind) => d.label || `${kind} ${i + 1}`;
    UI.devices.inputs = list.filter((d) => d.kind === 'audioinput' && d.deviceId !== 'communications').map((d, i) => [d.deviceId, name(d, i, 'Microphone')]);
    UI.devices.outputs = list.filter((d) => d.kind === 'audiooutput' && d.deviceId !== 'communications').map((d, i) => [d.deviceId, name(d, i, 'Speaker')]);
  } catch { /* enumerateDevices unavailable */ }
}

export async function setDevice(kind, id) {
  S.devices[kind] = id;
  save();
  await E.setDevices({ [kind]: id });
  S.devices = { ...E.devices };
  refresh();
}

// ---------- hotkeys ----------
const CODE_MAP = {
  NumpadAdd: 'numadd', NumpadSubtract: 'numsub', NumpadMultiply: 'nummult', NumpadDivide: 'numdiv', NumpadDecimal: 'numdec',
  Space: 'Space', ArrowUp: 'Up', ArrowDown: 'Down', ArrowLeft: 'Left', ArrowRight: 'Right', Insert: 'Insert', Delete: 'Delete',
  Home: 'Home', End: 'End', PageUp: 'PageUp', PageDown: 'PageDown', Pause: 'Pause', ScrollLock: 'Scrolllock',
};
export function keyFromEvent(e) {
  const c = e.code;
  let k = null;
  if (/^Key[A-Z]$/.test(c)) k = c.slice(3);
  else if (/^Digit\d$/.test(c)) k = c.slice(5);
  else if (/^Numpad\d$/.test(c)) k = 'num' + c.slice(6);
  else if (/^F([1-9]|1\d|2[0-4])$/.test(c)) k = c;
  else k = CODE_MAP[c] || null;
  if (!k) return null;
  return [e.ctrlKey && 'Ctrl', e.altKey && 'Alt', e.shiftKey && 'Shift', e.metaKey && 'Super', k].filter(Boolean).join('+');
}
export const showKey = (acc) => (acc || '').replace(/num(\d)/, 'Num $1').replace('numadd', 'Num +').replace('numsub', 'Num −').replace('nummult', 'Num ×').replace('numdiv', 'Num ÷').replace('numdec', 'Num .').replace(/\+/g, ' + ').replace(' +  + ', ' + +');
export const globalSafe = (acc) => !!acc && (/(^|\+)(Ctrl|Alt|Super)\+/.test(acc) || /(^|\+)(F\d+|num\w+|Pause|Scrolllock)$/.test(acc));

export function bindings() {
  const list = [];
  for (const [id, label] of HOTKEY_ACTIONS) if (S.hotkeys[id]) list.push({ key: 'act:' + id, acc: S.hotkeys[id], label, run: () => runAction(id) });
  for (const s of Object.values(S.sounds)) if (s.hotkey) list.push({ key: 'snd:' + s.id, acc: s.hotkey, label: 'Play "' + s.name + '"', run: (t0) => act.padPress(s.id, t0) });
  for (const q of S.sequences) if (q.hotkey) list.push({ key: 'seq:' + q.id, acc: q.hotkey, label: 'Sequence "' + q.name + '"', run: () => act.playSequence(q.id) });
  for (const [pid, acc] of Object.entries(S.presetHotkeys)) { const p = presetById(pid); if (p && acc) list.push({ key: 'pre:' + pid, acc, label: 'Voice "' + p.name + '"', run: () => act.applyPreset(pid) }); }
  return list;
}
export const findConflict = (acc, exceptKey) => bindings().find((b) => b.acc === acc && b.key !== exceptKey);

function runAction(id) {
  const map = {
    mute: act.toggleMute, toggleChanger: act.toggleChanger, toggleMic: act.toggleMic, stopAll: act.stopAll,
    nextPreset: () => act.cyclePreset(1), prevPreset: () => act.cyclePreset(-1), nextPage: () => act.setPage(1), prevPage: () => act.setPage(-1),
    random: act.random, compact: () => act.compact(),
    ptt: () => setPtt(!E.opts.pttHeld), // global shortcuts only report key presses, so globally PTT toggles
  };
  map[id]?.();
}
function setPtt(on) { if (E.opts.pttHeld !== on) { E.setOpts({ pttHeld: on }); updateTop(); document.querySelectorAll('.hold-btn').forEach((b) => b.classList.toggle('held', on)); } }
export { setPtt };

let globalSet = new Set();
let regTimer = null;
export function registerHotkeys() {
  clearTimeout(regTimer);
  regTimer = setTimeout(async () => {
    if (!desktop) return;
    const accs = S.settings.globalHotkeys ? [...new Set(bindings().map((b) => b.acc).filter(globalSafe))] : [];
    try {
      const res = await desktop.setHotkeys(accs);
      globalSet = new Set(res.ok);
      UI.globalFailed = res.failed;
      if (res.failed.length) toast('Some hotkeys are used by another app and only work inside VoxLab: ' + res.failed.map(showKey).join(', '));
    } catch (err) { console.error(err); }
  }, 150);
}

function onKey(e, down) {
  if (UI.capture) return;
  const t = e.target;
  const typing = t && (t.tagName === 'INPUT' && !['range', 'checkbox', 'color'].includes(t.type) || t.tagName === 'TEXTAREA' || t.tagName === 'SELECT');
  if (typing || modalOpen()) return;
  const acc = keyFromEvent(e);
  if (!acc) return;
  if (acc === S.hotkeys.ptt) {
    e.preventDefault();
    if (!e.repeat) setPtt(down);
    return;
  }
  if (!down || e.repeat) return;
  if (globalSet.has(acc)) return; // the desktop app handles it as a global shortcut
  const b = bindings().find((x) => x.acc === acc);
  if (b) { e.preventDefault(); b.run(e.timeStamp); }
}

function onGlobalHotkey(acc) {
  const b = bindings().find((x) => x.acc === acc);
  if (b) b.run(performance.now());
}

// ---------- rendering ----------
let viewArg = null;
export function go(view, arg = null) { S.view = view; viewArg = arg; save(); closeMenu(); refresh(true); }

export function setBanner(b) { UI.banner = b; renderBanner(); }

function renderBanner() {
  const el = document.getElementById('banner');
  el.replaceChildren();
  el.className = 'hidden';
  if (!UI.banner) return;
  el.className = 'banner ' + (UI.banner.kind || '');
  el.setAttribute('role', 'alert');
  el.append(h('span', {}, UI.banner.text), h('span', { class: 'spacer' }));
  if (UI.banner.action) el.append(btn(UI.banner.action[0], UI.banner.action[1], { size: 'sm' }));
  el.append(btn('', () => setBanner(null), { icon: 'x', kind: 'ghost', size: 'sm', aria: 'Dismiss' }));
}

function buildSidebar() {
  const nav = h('nav', { class: 'nav', 'aria-label': 'Sections' }, NAV.map(([id, label, ic]) =>
    h('button', { type: 'button', class: 'nav-item', 'data-view': id, onclick: () => go(id) }, icon(ic), h('span', {}, label))));
  const foot = h('div', { class: 'side-foot' },
    h('div', { class: 'tiny muted' }, 'Profile'),
    h('select', { id: 'profileSel', 'aria-label': 'Audio profile', onchange: (e) => { if (e.target.value) act.applyProfile(e.target.value); e.target.value = ''; } }),
    h('div', { class: 'tiny faint', id: 'latencyNote' }, ''),
    h('button', { type: 'button', class: 'privacy-badge', onclick: () => go('privacy'), title: 'Open Privacy & Security' }, icon('shield'), h('span', {}, 'Offline · no account · no tracking'), h('span', { class: 'tiny faint', id: 'blockedNote' }, '')),
  );
  return h('aside', { class: 'sidebar' },
    h('div', { class: 'brand' }, h('div', { class: 'brand-mark' }, icon('logo')), h('div', {}, h('b', {}, 'VoxLab'), h('small', {}, 'voice changer & soundboard'))),
    nav, foot);
}

function updateSidebar() {
  document.querySelectorAll('.nav-item').forEach((b) => b.setAttribute('aria-current', b.dataset.view === S.view ? 'page' : 'false'));
  const sel = document.getElementById('profileSel');
  if (sel) {
    sel.replaceChildren(h('option', { value: '' }, S.profiles.length ? 'Switch profile…' : 'No profiles yet'), ...S.profiles.map((p) => h('option', { value: p.id }, (p.icon || '🎛️') + ' ' + p.name)));
  }
  const bn = document.getElementById('blockedNote');
  if (bn) bn.textContent = desktop ? `${UI.blocked} blocked` : '';
  const ln = document.getElementById('latencyNote');
  if (ln) ln.textContent = E.ctx ? `Audio ${E.ctx.sampleRate / 1000} kHz · about ${E.latencyMs()} ms delay` : 'Audio engine starting…';
}

export function updateTop() {
  const top = document.getElementById('topbar');
  if (!top) return;
  const p = presetById(S.activePreset);
  const recState = E.recState;
  top.replaceChildren(...[
    h('div', { class: 'top-group' },
      h('button', { type: 'button', class: 'btn' + (E.micOn ? ' live' : ' primary'), onclick: act.toggleMic, title: E.micOn ? 'Microphone is on. Click to turn it off.' : 'Start the microphone' },
        h('span', { class: 'dot' + (E.micOn ? ' on' : '') }), E.micOn ? 'Mic live' : 'Start mic'),
      h('button', { type: 'button', class: 'switch', role: 'switch', 'aria-checked': String(S.audio.changerOn), onclick: act.toggleChanger, title: 'Voice changer on/off' },
        h('span', { class: 'track' }), h('span', { class: 'small' }, 'Changer')),
      btn(E.opts.muted ? 'Muted' : '', act.toggleMute, { icon: E.opts.muted ? 'micOff' : 'mic', kind: E.opts.muted ? 'danger' : 'ghost', aria: E.opts.muted ? 'Unmute microphone' : 'Mute microphone', title: E.opts.muted ? 'Unmute microphone' : 'Mute microphone' }),
      S.audio.mode === 'ptt' ? h('span', { class: 'chip', title: 'Push-to-talk' }, h('span', { class: 'talk-dot' + (E.opts.pttHeld ? ' on' : ''), id: 'pttDot' }), 'PTT ', h('span', { class: 'kbd' }, showKey(S.hotkeys.ptt) || 'no key')) : null,
    ),
    h('div', { class: 'top-sep' }),
    h('button', { type: 'button', class: 'chip', onclick: () => go('changer'), title: 'Current voice' }, h('span', {}, p?.icon || '🎛️'), (p?.name || 'Custom') + (S.edited ? ' (edited)' : '')),
    h('div', { class: 'mini-meters', title: 'Input and output level' },
      h('span', { class: 'tiny faint' }, 'IN'), h('div', { class: 'meter' }, h('i', { 'data-meter': 'in' })),
      h('span', { class: 'tiny faint' }, 'OUT'), h('div', { class: 'meter' }, h('i', { 'data-meter': 'out' })),
      h('span', { class: 'led', 'data-led': 'any' }, 'CLIP'),
      h('span', { class: 'talk-dot', 'data-talk': '1', title: 'Lights up when your voice is going through' })),
    h('div', { class: 'spacer' }),
    recState !== 'idle' ? h('button', { type: 'button', class: 'rec-pill', onclick: () => go('recorder'), title: 'Recording in progress' }, h('span', { class: 'dot on' }), recState === 'paused' ? 'PAUSED ' : 'REC ', h('span', { id: 'recTime' }, '0:00')) : null,
    btn('Stop sounds', act.stopAll, { icon: 'stop', kind: 'ghost', size: 'sm', title: 'Stop all sounds (' + (showKey(S.hotkeys.stopAll) || 'no key') + ')' }),
    btn('', () => act.compact(true), { icon: 'minimize', kind: 'ghost', aria: 'Quick access mode (small window on top)', title: 'Quick access mode: small window that stays on top' }),
  ].filter(Boolean));
  collectTargets();
}

let lastView = null;
export function refresh(scrollTop = false) {
  if (document.body.classList.contains('compact')) { renderCompact(document.getElementById('compact')); updateTop(); collectTargets(); return; }
  const view = document.getElementById('view');
  const keep = scrollTop || lastView !== S.view ? 0 : view.scrollTop;
  const fn = VIEWS[S.view] || VIEWS.home;
  view.replaceChildren(fn(viewArg));
  viewArg = null;
  lastView = S.view;
  view.scrollTop = keep;
  updateTop();
  collectTargets();
  updateSidebar();
  updatePads();
}

export function updatePads() {
  document.querySelectorAll('.pad[data-id]').forEach((p) => {
    const prog = E.progress(p.dataset.id);
    p.classList.toggle('playing', !!prog && !prog.paused);
    p.classList.toggle('paused', !!prog?.paused);
    p.setAttribute('aria-pressed', String(!!prog));
  });
}

export function applyAppearance() {
  const r = document.documentElement, st = S.settings;
  const theme = st.theme === 'system' ? (matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark') : st.theme;
  r.dataset.theme = theme;
  r.dataset.contrast = st.contrast ? 'on' : 'off';
  r.dataset.motion = st.motion ? 'on' : 'off';
  r.dataset.buttons = st.buttons;
  r.style.setProperty('--accent', st.accent);
  accentColor = st.accent;
  r.style.setProperty('--scale', st.scale);
  const rgb = parseInt(st.accent.slice(1), 16), lum = (((rgb >> 16) & 255) * 0.299 + ((rgb >> 8) & 255) * 0.587 + (rgb & 255) * 0.114) / 255;
  r.style.setProperty('--accent-ink', lum > 0.62 ? '#111' : '#fff');
}

// ---------- live loop: meters, visualizers, pad progress, record timer ----------
// Elements are looked up once per render (not 60 times a second), and the loop does nothing
// for parts of the screen that are not shown.
let lastClipToast = 0;
let T = null;
let accentColor = '#7c6cf2';
export function collectTargets() { T = null; idleDrawn = false; }
function targets() {
  if (T) return T;
  const q = (sel) => [...document.querySelectorAll(sel)];
  T = {
    mIn: q('[data-meter="in"]'), mOut: q('[data-meter="out"]'), dIn: q('[data-db="in"]'), dOut: q('[data-db="out"]'),
    lIn: q('[data-led="in"]'), lOut: q('[data-led="out"]'), lAny: q('[data-led="any"]'), talk: q('[data-talk]'),
    orbs: q('.mic-orb'), pads: q('.pad[data-id]').map((p) => ({ el: p, id: p.dataset.id, bar: p.querySelector('.pad-prog'), last: '' })),
    viz: q('canvas[data-viz]'), rec: document.getElementById('recTime'),
  };
  return T;
}
const pct = (db) => Math.max(0, Math.min(100, ((db + 60) / 60) * 100));
const setW = (els, v) => { const w = v.toFixed(1) + '%'; for (const m of els) if (m.style.width !== w) m.style.width = w; };
const setT = (els, v) => { for (const m of els) if (m.textContent !== v) m.textContent = v; };
const setC = (els, cls, on) => { for (const m of els) if (m.classList.contains(cls) !== on) m.classList.toggle(cls, on); };

let idleDrawn = false;
function loop() {
  requestAnimationFrame(loop);
  if (document.hidden || !E.ctx) return;
  const t = targets();
  // nothing can move when the mic is off and nothing plays: draw the resting state once, then sleep
  const quiet = !E.micOn && !E.playing.length && !E.previewing && E.recState === 'idle' && !E._loopTest;
  if (quiet) {
    if (idleDrawn) return;
    idleDrawn = true;
  } else idleDrawn = false;
  const needLevels = t.mIn.length || t.mOut.length || t.talk.length || t.lAny.length || t.orbs.length;
  if (needLevels) {
    const lv = E.levels();
    setW(t.mIn, pct(lv.in.peak)); setW(t.mOut, pct(lv.out.peak));
    setT(t.dIn, lv.in.peak > -100 ? Math.round(lv.in.peak) + ' dB' : '–∞');
    setT(t.dOut, lv.out.peak > -100 ? Math.round(lv.out.peak) + ' dB' : '–∞');
    setC(t.lIn, 'on', lv.in.clip); setC(t.lOut, 'on', lv.out.clip); setC(t.lAny, 'on', lv.in.clip || lv.out.clip);
    const talking = E.micOn && E.gateOpen && !E.opts.muted && (S.audio.mode !== 'ptt' || E.opts.pttHeld) && lv.in.peak > -55;
    setC(t.talk, 'on', talking);
    const lvl = E.micOn ? Math.max(0, (lv.in.rms + 50) / 50).toFixed(2) : '0';
    for (const o of t.orbs) o.style.setProperty('--lvl', lvl);
    if ((lv.in.clip || lv.out.clip) && performance.now() - lastClipToast > 20000 && E.micOn) {
      lastClipToast = performance.now();
      toast(lv.in.clip ? 'Your microphone is clipping (too loud). Lower Input volume or move back from the mic.' : 'Output is clipping. Lower the voice volume or soundboard volume.', 'error');
    }
  }
  if (E.playing.length || t.pads.some((p) => p.last)) {
    for (const p of t.pads) {
      const prog = E.progress(p.id);
      const w = prog ? Math.round(Math.min(1, prog.p) * 100) + '%' : '';
      if (w !== p.last) { p.last = w; if (p.bar) p.bar.style.width = w || '0'; }
    }
  }
  if (t.rec && UI.recStart) {
    const paused = E.recState === 'paused' ? performance.now() - UI.recPauseAt : 0;
    const s = (performance.now() - UI.recStart - UI.recPausedFor - paused) / 1000;
    const txt = Math.floor(s / 60) + ':' + String(Math.floor(s % 60)).padStart(2, '0');
    if (t.rec.textContent !== txt) t.rec.textContent = txt;
  }
  for (const cv of t.viz) drawViz(cv);
}

const fbuf = new Uint8Array(1024), tbuf = new Float32Array(2048);
function drawViz(cv) {
  if (!cv.isConnected) return;
  const dpr = devicePixelRatio || 1, w = cv.clientWidth, hh = cv.clientHeight;
  if (!w || !hh) return;
  if (cv.width !== Math.round(w * dpr)) { cv.width = Math.round(w * dpr); cv.height = Math.round(hh * dpr); }
  const g = cv.getContext('2d');
  g.setTransform(dpr, 0, 0, dpr, 0, 0);
  g.clearRect(0, 0, w, hh);
  if (cv.dataset.viz === 'wave') {
    E.anOut.getFloatTimeDomainData(tbuf);
    g.strokeStyle = accentColor; g.lineWidth = 1.5; g.beginPath();
    for (let x = 0; x < w; x++) { const v = tbuf[Math.floor((x / w) * tbuf.length)]; const y = hh / 2 - v * hh * 0.45; x ? g.lineTo(x, y) : g.moveTo(x, y); }
    g.stroke();
    return;
  }
  const bars = Math.max(24, Math.min(80, Math.floor(w / 8))), bw = w / bars, mid = hh * 0.62;
  const draw = (an, up, color, alpha) => {
    an.getByteFrequencyData(fbuf);
    g.fillStyle = color; g.globalAlpha = alpha;
    for (let i = 0; i < bars; i++) {
      const idx = Math.floor(Math.pow(i / bars, 1.7) * 380) + 1;
      const v = fbuf[idx] / 255, bh = Math.max(1, v * (up ? mid - 6 : hh - mid - 4));
      const x = i * bw + 1, rw = Math.max(1, bw - 2);
      if (up) g.fillRect(x, mid - bh, rw, bh); else g.fillRect(x, mid + 2, rw, bh);
    }
    g.globalAlpha = 1;
  };
  draw(E.anRouted, true, accentColor, 0.9);
  draw(E.anIn, false, '#5eb8c9', 0.45);
}

// ---------- start ----------
async function start() {
  applyAppearance();
  const app = document.getElementById('app');
  app.replaceChildren(
    h('div', { class: 'shell' }, buildSidebar(),
      h('div', { class: 'main' }, h('header', { class: 'topbar', id: 'topbar' }), h('div', { id: 'banner', class: 'hidden' }), h('main', { class: 'view', id: 'view', tabindex: '-1' }))),
    h('div', { class: 'compact-ui', id: 'compact' }),
  );
  E.getBlob = (id) => blobs.get(id);
  E.voice = cloneVoice(S.voice);
  Object.assign(E.opts, S.audio, { muted: false, pttHeld: false });
  Object.assign(E.devices, S.devices);
  E.addEventListener('mic', () => { updateTop(); refresh(); });
  E.addEventListener('micLost', async () => {
    const lostName = UI.devices.inputs.find((d) => d[0] === S.devices.input)?.[1] || 'Your microphone';
    if (E.recState !== 'idle' && ['mic', 'voice'].includes(S.settings.recSource)) await act.stopRecording('Microphone disconnected, recording stopped.');
    await refreshDevices();
    const other = UI.devices.inputs.find((d) => d[0] !== S.devices.input);
    setBanner({ text: `${lostName} was disconnected. Voice processing stopped safely.`, kind: 'error',
      action: other ? ['Use ' + other[1], async () => { await setDevice('input', other[0]); await act.startMic(); }] : ['Reconnect', () => act.startMic()] });
  });
  E.addEventListener('warning', (e) => toast(e.detail, 'error'));
  E.addEventListener('playing', updatePads);
  E.addEventListener('rec', () => updateTop());
  E.addEventListener('preview', () => refresh());
  addEventListener('keydown', (e) => onKey(e, true));
  addEventListener('keyup', (e) => onKey(e, false));
  addEventListener('blur', () => { if (S.audio.mode === 'ptt' && !globalSet.has(S.hotkeys.ptt)) setPtt(false); });
  addEventListener('voxlab-save-error', () => toast('Could not save settings: storage is full. Remove some imported sounds or recordings.', 'error'));
  matchMedia('(prefers-color-scheme: light)').addEventListener('change', applyAppearance);
  desktop?.onHotkey(onGlobalHotkey);
  desktop?.onNetBlocked((n) => { UI.blocked = n; updateSidebar(); });
  if (await native.init()) {
    let queued = false;
    E.onParams = () => { // forward setting changes to the native engine, at most every 10 ms
      if (!E.nativeRunning || queued) return;
      queued = true;
      setTimeout(() => { queued = false; native.sync(S.voice, E.opts).catch(() => {}); }, 10);
    };
    E.nativeLevels = () => {
      if (!E.nativeRunning) return null;
      const now = performance.now(), l = native.levels;
      return { in: { peak: l.in, rms: l.in - 6, clip: now - native.clipAt.in < 1200 }, out: { peak: l.out, rms: l.out - 6, clip: now - native.clipAt.out < 1200 } };
    };
    native.on((e) => {
      if (e.event === 'levels') { if (e.gate !== E.gateOpen) E.gateOpen = e.gate; }
      else if ((e.event === 'lost' || e.event === 'exit') && E.nativeRunning) {
        E.nativeRunning = false;
        E.emit('mic', false);
        setBanner({ text: e.event === 'lost' ? `Your ${e.which === 'output' ? 'output device' : 'microphone'} was disconnected. The native engine stopped safely.` : 'The native engine stopped unexpectedly. VoxLab itself is fine.',
          kind: 'error', action: ['Restart', () => act.startMic()] });
      }
    });
    if (S.settings.engine === 'native') native.listDevices().catch(() => {});
  }
  if (desktop) {
    try { UI.info = await desktop.info(); UI.blocked = UI.info.blockedCount; if (UI.info.dataNote) toast(UI.info.dataNote); } catch (err) { console.error(err); }
  }
  desktop?.onCompactExit?.(() => act.compact(false));
  const unlock = () => E.resume();
  addEventListener('pointerdown', unlock);
  addEventListener('keydown', unlock);

  refresh(true);
  try {
    await E.init(bufferHint());
  } catch (err) {
    setBanner({ text: 'The audio engine could not start: ' + err.message, kind: 'error' });
  }
  S.devices = { ...E.devices };
  await refreshDevices();
  navigator.mediaDevices?.addEventListener?.('devicechange', async () => {
    await refreshDevices();
    const ids = (l) => l.map((d) => d[0]);
    const lost = [];
    if (S.devices.output !== 'default' && !ids(UI.devices.outputs).includes(S.devices.output)) { lost.push('output'); await setDevice('output', 'default'); }
    if (S.devices.monitor !== 'default' && !ids(UI.devices.outputs).includes(S.devices.monitor)) { lost.push('headphones'); await setDevice('monitor', 'default'); }
    if (lost.length) setBanner({ text: 'An audio device was disconnected (' + lost.join(', ') + '). VoxLab switched to the default device.', kind: '' });
    else refresh();
  });
  registerHotkeys();
  requestAnimationFrame(loop);
  refresh();
  performance.mark('voxlab-ready'); // used by the startup benchmark (local only)
  console.info('VoxLab ready', UI.info?.version || ''); // local log line; the Windows test looks for it
  // decode the current page and favorites in the background so the first press is instant too
  E.preload([...curPage().sounds.map((id) => S.sounds[id]), ...Object.values(S.sounds).filter((x) => x.favorite)].filter(Boolean));
  if (!S.onboarded) startOnboarding();
  else if (S.settings.micOnLaunch) act.startMic();
}

start();
