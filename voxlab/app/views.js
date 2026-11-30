// VoxLab screens. Each view function returns a fresh DOM tree built from the current state.
import { S, E, UI, act, save, go, refresh, updateTop, updatePads, curPage, allPresets, presetById, refreshDevices, setDevice, registerHotkeys,
  keyFromEvent, showKey, globalSafe, findConflict, bindings, setPtt, desktop, CATEGORIES, CAT_COLORS, HOTKEY_ACTIONS, WIDGETS, soundFromLibrary,
  applyAppearance, setBanner, native } from './app.js';
import { DEFAULT_VOICE, DEFAULT_ORDER, MODULE_NAMES, EQ_BANDS, cloneVoice, encodeWav, moduleActive } from './engine.js';
import { LIBRARY, LICENSE, durationOf } from './synth.js';
import { blobs, recordings, uid, saveState, clearState, blobToDataURL, dataURLToBlob } from './store.js';
import { vault } from './vault.js';
import { loadRecs, cachedRecs, dropRecCache, recBlob, saveRec, protectRec, unprotectRec } from './recs.js';
import { viewPrivacy, ensureUnlocked, lockVault, makePresetPrivate, makePresetPublic, savePrivatePresets, helpLink, askPassword, loadPrivatePresets } from './privacy.js';
import { sealWithPassword, openWithPassword } from './vault.js';
import { h, icon, btn, slider, toggle, seg, select, field, modal, closeModal, confirmBox, promptBox, menu, toast, fmtTime, fmtDur, fmtSize, download, pickFiles, drawWave } from './ui.js';

const PALETTE = ['#8b5cf6', '#6366f1', '#3b82f6', '#06b6d4', '#14b8a6', '#22c55e', '#84cc16', '#eab308', '#f97316', '#ef4444', '#f43f5e', '#ec4899', '#64748b'];
const EMOJI = ['🎵', '🔊', '😂', '🤣', '😱', '👏', '🔥', '💀', '🎉', '💥', '⚡', '🚨', '🎮', '👾', '🏆', '❤️', '👀', '🤖', '🐶', '🐱', '🦆', '🎺', '🥁', '🔔', '📢', '🍿', '😎', '🤡', '👻', '💸'];
const ACCENTS = ['#8b5cf6', '#06b6d4', '#22c55e', '#f43f5e', '#f97316', '#eab308', '#ec4899', '#3b82f6'];
const adv = () => S.settings.mode === 'advanced';
const db = (v) => (v > 0 ? '+' : '') + v.toFixed(1) + ' dB';
const pctf = (v) => Math.round(v * 100) + '%';

function head(title, sub, ...right) {
  return h('div', { class: 'view-head' }, h('div', {}, h('h1', {}, title), sub ? h('p', {}, sub) : null), h('div', { class: 'spacer' }), ...right);
}
function panel(title, sub, ...kids) {
  return h('section', { class: 'panel' }, title ? h('div', { class: 'panel-head' }, h('div', {}, h('h2', {}, title), sub ? h('p', {}, sub) : null)) : null, ...kids);
}
function panelX(title, sub, right, ...kids) {
  return h('section', { class: 'panel' }, h('div', { class: 'panel-head' }, h('div', {}, h('h2', {}, title), sub ? h('p', {}, sub) : null), h('div', { class: 'spacer' }), right), ...kids);
}
const empty = (text) => h('div', { class: 'board-empty' }, text);

// ---------- shared pieces ----------
function meters() {
  const row = (k, label) => h('div', { class: 'meter-row' }, h('span', {}, label), h('div', { class: 'meter' }, h('i', { 'data-meter': k })), h('span', { 'data-db': k }, '–∞'));
  return h('div', { class: 'meters' },
    row('in', 'Mic'), row('out', 'Out'),
    h('div', { class: 'row small muted' }, h('span', { class: 'led', 'data-led': 'in' }, 'MIC CLIP'), h('span', { class: 'led', 'data-led': 'out' }, 'OUT CLIP'),
      h('span', { class: 'spacer' }), h('span', { class: 'talk-dot', 'data-talk': '1' }), 'Voice going out'));
}

function viz(tall = false) {
  return h('div', { class: 'stack', style: { gap: '6px' } },
    h('canvas', { class: 'viz' + (tall ? ' tall' : ''), 'data-viz': 'spectrum', role: 'img', 'aria-label': 'Live audio visualizer: top shows what others hear, bottom shows your microphone' }),
    h('div', { class: 'legend' }, h('span', {}, h('i', { style: { background: 'var(--accent)' } }), 'What others hear'), h('span', {}, h('i', { style: { background: '#5eb8c9' } }), 'Your microphone')));
}

function deviceSelect(kind, label) {
  const list = kind === 'input' ? UI.devices.inputs : UI.devices.outputs;
  const def = list.find((d) => d[0] === 'default');
  const opts = [['default', def ? def[1] : 'System default'], ...list.filter((d) => d[0] !== 'default')];
  if (!opts.some((o) => o[0] === S.devices[kind])) opts.push([S.devices[kind], 'Saved device (not connected)']);
  return select(label, opts, S.devices[kind], (v) => setDevice(kind, v));
}

function presetChips(ids) {
  return h('div', { class: 'preset-chips' }, ids.map((id) => presetById(id)).filter(Boolean).map((p) =>
    h('button', { type: 'button', class: 'preset-chip', 'aria-pressed': String(S.activePreset === p.id), vars: { '--c': p.color }, onclick: () => act.applyPreset(p.id), title: p.desc }, p.icon, ' ', p.name)));
}

export function makePad(s, opts = {}) {
  const pad = h('div', {
    class: 'pad', role: 'button', tabindex: '0', 'data-id': s.id, vars: { '--c': s.color || '#64748b' }, 'aria-pressed': 'false',
    'aria-label': s.name + (s.hotkey ? ', hotkey ' + showKey(s.hotkey) : '') + (s.loop ? ', loops' : ''), title: s.desc || s.name,
    draggable: opts.draggable ? 'true' : null,
    // fire on press, not release: a click only arrives when the button is let go (~100 ms later)
    onpointerdown: (e) => { if (e.button !== 0 || opts.draggable || e.target.closest('.pad-more')) return; act.padPress(s.id, e.timeStamp); },
    onclick: (e) => { if (opts.draggable && !e.target.closest('.pad-more')) act.padPress(s.id, e.timeStamp); },
    onkeydown: (e) => { if ((e.key === 'Enter' || e.key === ' ') && !e.repeat) { e.preventDefault(); e.stopPropagation(); act.padPress(s.id, e.timeStamp); } if (e.key === 'ContextMenu') { e.preventDefault(); const r = pad.getBoundingClientRect(); padMenu(s.id, r.left, r.bottom); } },
    oncontextmenu: (e) => { e.preventDefault(); padMenu(s.id, e.clientX, e.clientY); },
  },
  h('div', { class: 'pad-meta' }, h('span', { class: 'pad-flags' }, s.favorite ? '★' : '', s.loop ? ' ⟲' : ''), h('span', { class: 'pad-dur' }, fmtDur(s.trimEnd ? s.trimEnd - (s.trimStart || 0) : s.duration || 0))),
  s.image ? h('img', { class: 'pad-img', src: s.image, alt: '' }) : h('span', { class: 'pad-ico', 'aria-hidden': 'true' }, s.icon || '🎵'),
  h('span', { class: 'pad-name' }, s.name),
  s.hotkey ? h('span', { class: 'pad-key kbd' }, showKey(s.hotkey)) : null,
  h('span', { class: 'pad-prog' }),
  h('button', { type: 'button', class: 'pad-more', 'aria-label': 'More for ' + s.name, onclick: (e) => { e.stopPropagation(); const r = e.currentTarget.getBoundingClientRect(); padMenu(s.id, r.left, r.bottom); } }, '⋯'));
  if (opts.draggable) {
    pad.addEventListener('dragstart', (e) => { e.dataTransfer.setData('text/voxlab-pad', s.id); e.dataTransfer.effectAllowed = 'move'; });
    pad.addEventListener('dragover', (e) => { if (e.dataTransfer.types.includes('text/voxlab-pad')) { e.preventDefault(); pad.classList.add('drag-over'); } });
    pad.addEventListener('dragleave', () => pad.classList.remove('drag-over'));
    pad.addEventListener('drop', (e) => {
      const from = e.dataTransfer.getData('text/voxlab-pad');
      pad.classList.remove('drag-over');
      if (!from || from === s.id) return;
      e.preventDefault(); e.stopPropagation();
      moveInPage(from, s.id);
    });
  }
  return pad;
}

function moveInPage(fromId, toId) {
  const list = curPage().sounds, a = list.indexOf(fromId), b = list.indexOf(toId);
  if (a < 0 || b < 0) return;
  list.splice(a, 1);
  list.splice(b, 0, fromId);
  save(); refresh();
}

function padMenu(id, x, y) {
  const s = S.sounds[id];
  const prog = E.progress(id);
  const onPage = curPage().sounds.includes(id);
  menu(x, y, [
    { label: 'Play', icon: 'play', onClick: () => act.playSound(id) },
    { label: 'Preview in headphones only', icon: 'headphones', onClick: () => act.playSound(id, { preview: true }) },
    prog ? (prog.paused ? { label: 'Resume', icon: 'play', onClick: () => E.resumeSound(id) } : { label: 'Pause', icon: 'pause', onClick: () => E.pause(id) }) : null,
    { label: 'Restart', icon: 'restart', onClick: () => { E.stop(id); act.playSound(id); } },
    prog ? { label: 'Stop', icon: 'stop', onClick: () => E.stop(id) } : null,
    '-',
    { label: 'Edit…', icon: 'edit', onClick: () => editSound(id) },
    { label: s.favorite ? 'Remove from favorites' : 'Add to favorites', icon: 'star', onClick: () => { s.favorite = !s.favorite; save(); refresh(); } },
    { label: 'Duplicate', icon: 'copy', onClick: () => duplicateSound(id) },
    { label: 'Move or copy to page…', icon: 'folder', onClick: () => movePageDialog(id) },
    '-',
    onPage ? { label: 'Remove from this page', icon: 'trash', danger: true, onClick: () => removeFromPage(id) } : null,
    { label: 'Delete sound everywhere', icon: 'trash', danger: true, onClick: () => deleteSound(id) },
  ].filter(Boolean));
}

function duplicateSound(id) {
  const s = S.sounds[id], copy = { ...structuredClone(s), id: uid(), name: s.name + ' copy', hotkey: '', plays: 0 };
  S.sounds[copy.id] = copy;
  const page = S.pages.find((p) => p.sounds.includes(id)) || curPage();
  page.sounds.splice(page.sounds.indexOf(id) + 1, 0, copy.id);
  save(); refresh(); toast('Duplicated "' + s.name + '"');
}

function movePageDialog(id) {
  let target = S.pages.find((p) => p.id !== S.activePage)?.id || S.activePage, mode = 'copy';
  modal('Move or copy "' + S.sounds[id].name + '"', h('div', { class: 'stack' },
    select('To page', S.pages.map((p) => [p.id, p.name]), target, (v) => (target = v)),
    seg([['copy', 'Copy (keep here too)'], ['move', 'Move']], mode, (v) => (mode = v), 'Move or copy')),
  [{ label: 'Cancel', kind: 'ghost' }, { label: 'Done', kind: 'primary', onClick: () => {
    const to = S.pages.find((p) => p.id === target);
    if (!to.sounds.includes(id)) to.sounds.push(id);
    if (mode === 'move' && target !== S.activePage) curPage().sounds = curPage().sounds.filter((x) => x !== id);
    save(); refresh();
  } }]);
}

function removeFromPage(id) {
  const page = curPage();
  page.sounds = page.sounds.filter((x) => x !== id);
  if (!S.pages.some((p) => p.sounds.includes(id))) return deleteSound(id, true);
  save(); refresh();
}

async function deleteSound(id, skipConfirm = false) {
  const s = S.sounds[id];
  if (!s) return;
  if (!skipConfirm && !(await confirmBox('Delete sound', `Delete "${s.name}" from every page? This can't be undone.`, 'Delete', true))) return;
  E.stop(id);
  for (const p of S.pages) p.sounds = p.sounds.filter((x) => x !== id);
  for (const q of S.sequences) q.steps = q.steps.filter((st) => st.sound !== id);
  if (s.source.type === 'file' && !Object.values(S.sounds).some((o) => o.id !== id && o.source.blobId === s.source.blobId)) blobs.del(s.source.blobId).catch(() => {});
  delete S.sounds[id];
  save(); registerHotkeys(); refresh();
  toast('Deleted "' + s.name + '"');
}

// Hotkey capture button. bindKey identifies the binding so it is not reported as conflicting with itself.
function hotkeyButton(acc, bindKey, onSet) {
  const b = h('button', { type: 'button', class: 'btn sm', title: 'Click, then press a key. Esc cancels, Backspace clears.' }, acc ? h('span', { class: 'kbd' }, showKey(acc)) : 'Set key');
  b.addEventListener('click', () => {
    if (UI.capture) return;
    UI.capture = true;
    b.replaceChildren('Press a key…');
    const restore = () => b.replaceChildren(acc ? h('span', { class: 'kbd' }, showKey(acc)) : 'Set key');
    // capture ends if the button goes away (dialog closed), the window loses focus, or after 10 s,
    // so a stale capture can never grab the next key you press somewhere else
    const done = () => { UI.capture = false; removeEventListener('keydown', onKeyCap, true); removeEventListener('blur', cancel); clearTimeout(timer); };
    const cancel = () => { done(); if (b.isConnected) restore(); };
    const timer = setTimeout(cancel, 10000);
    addEventListener('blur', cancel);
    const onKeyCap = async (e) => {
      if (!b.isConnected) return cancel();
      if (['Control', 'Shift', 'Alt', 'Meta'].includes(e.key)) return;
      e.preventDefault(); e.stopPropagation();
      done();
      if (e.key === 'Escape') { b.replaceChildren(acc ? h('span', { class: 'kbd' }, showKey(acc)) : 'Set key'); return; }
      if ((e.key === 'Backspace' || e.key === 'Delete') && !e.ctrlKey && !e.altKey && !e.shiftKey) { onSet(''); registerHotkeys(); return; }
      const next = keyFromEvent(e);
      if (!next) { toast('That key cannot be used. Try a letter, number, F-key or numpad key.'); b.replaceChildren(acc ? h('span', { class: 'kbd' }, showKey(acc)) : 'Set key'); return; }
      const clash = findConflict(next, bindKey);
      if (clash) {
        const ok = await confirmBox('Key already used', `${showKey(next)} is already used for: ${clash.label}. Move it here?`, 'Move key');
        if (!ok) { refresh(); return; }
        clearBinding(clash.key);
      }
      onSet(next);
      if (desktop && S.settings.globalHotkeys && !globalSafe(next)) toast(showKey(next) + ' works only while VoxLab is focused. Add Ctrl or Alt, or use an F-key or numpad key, to make it work in games too.');
      registerHotkeys();
    };
    addEventListener('keydown', onKeyCap, true);
  });
  return b;
}

function clearBinding(key) {
  const [type, id] = [key.slice(0, 3), key.slice(4)];
  if (type === 'act') S.hotkeys[id] = '';
  if (type === 'snd' && S.sounds[id]) S.sounds[id].hotkey = '';
  if (type === 'seq') { const q = S.sequences.find((x) => x.id === id); if (q) q.hotkey = ''; }
  if (type === 'pre') delete S.presetHotkeys[id];
  save();
}

// ---------- HOME ----------
// Text that refreshes itself while it is on screen (stops when the element is removed).
function liveText(fn, ms = 1000, cls = '') {
  const el = h('span', { class: cls }, fn());
  const id = setInterval(() => { if (!el.isConnected) return clearInterval(id); const v = fn(); if (el.textContent !== v) el.textContent = v; }, ms);
  return el;
}
export function deviceName(kind) {
  const list = kind === 'input' ? UI.devices.inputs : UI.devices.outputs;
  const d = list.find((x) => x[0] === S.devices[kind]) || list.find((x) => x[0] === 'default');
  return d ? d[1].replace(/^Default - /, '') : 'System default';
}
function healthLine() {
  if (E.nativeRunning && native.info) {
    const i = native.info, st = native.stats;
    return `Native ${i.output.mode} · ${(i.rate / 1000).toFixed(1)} kHz · ${i.input.periodFrames}/${i.output.periodFrames} frames · ${st ? st.underruns + st.outputStarved + ' dropouts' : 'starting'}`;
  }
  const li = E.latencyInfo();
  if (!li) return 'Starting…';
  if (li.state !== 'running') return 'Audio paused: click anywhere to resume';
  const under = li.playout ? `${li.playout.underrunEvents} dropouts` : li.render ? `${(li.render.underrunRatio * 100).toFixed(1)}% underruns` : 'dropouts: not reported';
  return `${(li.sampleRate / 1000).toFixed(1)} kHz · ${li.bufferFrames} frames · ${Math.round(li.baseMs + li.outputMs + li.pitchMs)} ms · ${under}`;
}
function statusStrip() {
  const p = presetById(S.activePreset);
  const rec = E.recState;
  const stat = (label, value, sub, extra, cls = '', onclick = null) => h(onclick ? 'button' : 'div', { type: onclick ? 'button' : null, class: 'stat ' + cls, onclick },
    h('div', { class: 'eyebrow' }, label), h('div', { class: 'stat-value', title: typeof value === 'string' ? value : null }, value), sub ? h('div', { class: 'stat-sub' }, sub) : null, extra);
  return h('div', { class: 'status-strip' },
    stat('Microphone', deviceName('input'), E.micOn ? (E.opts.muted ? 'Muted' : 'Live') : 'Off · press Start mic', h('div', { class: 'meter' }, h('i', { 'data-meter': 'in' })), E.micOn ? (E.opts.muted ? 'warn' : 'live') : '', () => go('settings')),
    stat('Send to', deviceName('output'), 'Headphones: ' + deviceName('monitor'), h('div', { class: 'meter' }, h('i', { 'data-meter': 'out' })), '', () => go('settings')),
    stat('Voice', h('span', {}, (p?.icon || '🎛️') + ' ' + (p?.name || 'Custom')), S.audio.changerOn ? 'Changer on' + (S.edited ? ' · edited' : '') : 'Changer off · clean voice', null, S.audio.changerOn ? 'on' : '', () => go('changer')),
    stat('Audio health', liveText(() => { const li = E.latencyInfo(); return li ? (li.state === 'running' ? 'Running' : 'Paused') : 'Starting'; }), liveText(healthLine, 1000), null, '', () => go('settings', 'engine')),
    stat('Recording', rec === 'idle' ? 'Not recording' : rec === 'paused' ? 'Paused' : 'Recording', rec === 'idle' ? 'Only when you press Record' : h('span', { id: 'recTime' }, '0:00'), null, rec !== 'idle' ? 'live' : '', () => go('recorder')));
}

function widget(id) {
  switch (id) {
    case 'live': return panel('Quick controls', null,
      h('div', { class: 'quick-grid' },
        h('div', { class: 'stack' },
          h('div', { class: 'row' }, h('button', { type: 'button', class: 'btn' + (E.micOn ? ' live' : ' primary'), onclick: act.toggleMic }, h('span', { class: 'dot' + (E.micOn ? ' on' : '') }), E.micOn ? 'Mic live' : 'Start mic'),
            toggle('Voice changer', S.audio.changerOn, (v) => act.setAudio({ changerOn: v }, true)),
            toggle('Hear myself', S.audio.monitor, (v) => act.setAudio({ monitor: v })),
            btn(E.opts.muted ? 'Unmute' : 'Mute', act.toggleMute, { icon: E.opts.muted ? 'micOff' : 'mic', kind: E.opts.muted ? 'danger' : '' })),
          slider({ label: 'Master volume', value: S.audio.master, min: 0, max: 1.5, step: 0.01, fmt: pctf, onInput: (v) => act.setAudio({ master: v }) }),
          slider({ label: 'Effect intensity', value: S.audio.intensity, min: 0, max: 1, step: 0.01, fmt: pctf, onInput: (v) => act.setAudio({ intensity: v }) }),
          slider({ label: 'Soundboard volume', value: S.audio.boardVol, min: 0, max: 1.5, step: 0.01, fmt: pctf, onInput: (v) => act.setAudio({ boardVol: v }) })),
        viz()));
    case 'presets': return panelX('Voices', 'Starred and recently used.', btn('All voices', () => go('changer'), { size: 'sm', kind: 'ghost' }),
      S.favPresets.length ? presetChips(S.favPresets) : h('p', { class: 'muted small' }, 'Star voices on the Voice Changer page to pin them here.'),
      S.recentPresets.length ? h('div', { class: 'stack', style: { marginTop: '12px' } }, h('div', { class: 'eyebrow' }, 'Recent'), presetChips(S.recentPresets.slice(0, 6))) : null);
    case 'sounds': {
      const favs = Object.values(S.sounds).filter((s) => s.favorite);
      return panelX('Favorite sounds', null, btn('Soundboard', () => go('board'), { size: 'sm', kind: 'ghost' }),
        favs.length ? h('div', { class: 'board', 'data-size': 's' }, favs.slice(0, 12).map((s) => makePad(s))) : h('p', { class: 'muted small' }, 'Star sounds on the soundboard to pin them here.'));
    }
    case 'recent': {
      const rec = Object.values(S.sounds).filter((s) => s.lastPlayed).sort((a, b) => b.lastPlayed - a.lastPlayed).slice(0, 8);
      return panel('Recently played', null, rec.length ? h('div', { class: 'board', 'data-size': 's' }, rec.map((s) => makePad(s))) : h('p', { class: 'muted small' }, 'Sounds you play show up here.'));
    }
    case 'devices': return panelX('Audio devices', null, btn('Setup guide', () => go('settings', 'routing'), { size: 'sm', kind: 'ghost' }),
      h('div', { class: 'stack' }, deviceSelect('input', 'Microphone'), deviceSelect('output', 'Send to (apps like Discord listen here)'), deviceSelect('monitor', 'Headphones (what you hear)')));
    case 'profiles': return panelX('Audio profiles', 'Whole setups, one click.', btn('Save current', saveProfile, { size: 'sm', icon: 'plus' }),
      S.profiles.length ? h('div', { class: 'row' }, S.profiles.map((p) => btn((p.icon || '🎛️') + ' ' + p.name, () => act.applyProfile(p.id)))) : h('p', { class: 'muted small' }, 'Save your setup as a profile (Gaming, Streaming…) and switch in one click.'));
    case 'recorder': return panelX('Quick recorder', null, btn('Open recorder', () => go('recorder'), { size: 'sm', kind: 'ghost' }), recorderControls(true));
  }
  return null;
}

function viewHome() {
  const ws = S.settings.widgets;
  const editBtn = btn(UI.dashEdit ? 'Done' : 'Customize', () => { UI.dashEdit = !UI.dashEdit; refresh(); }, { icon: UI.dashEdit ? 'check' : 'edit', kind: UI.dashEdit ? 'primary' : 'ghost', size: 'sm' });
  const grid = h('div', { class: 'dash' });
  ws.forEach((w, i) => {
    if (!w.on && !UI.dashEdit) return;
    const el = widget(w.id);
    if (!el) return;
    if (w.wide) el.classList.add('wide');
    if (UI.dashEdit) {
      const name = WIDGETS.find((x) => x[0] === w.id)?.[1];
      el.prepend(h('div', { class: 'row edit-bar' },
        h('b', { class: 'small' }, name), h('span', { class: 'spacer' }),
        toggle('Show', w.on, (v) => { w.on = v; save(); refresh(); }),
        toggle('Wide', w.wide, (v) => { w.wide = v; save(); refresh(); }),
        btn('', () => { if (i > 0) { ws.splice(i - 1, 0, ws.splice(i, 1)[0]); save(); refresh(); } }, { icon: 'up', size: 'sm', aria: 'Move ' + name + ' up', disabled: i === 0 }),
        btn('', () => { if (i < ws.length - 1) { ws.splice(i + 1, 0, ws.splice(i, 1)[0]); save(); refresh(); } }, { icon: 'down', size: 'sm', aria: 'Move ' + name + ' down', disabled: i === ws.length - 1 })));
      if (!w.on) el.classList.add('dimmed');
    }
    grid.append(el);
  });
  return h('div', {}, head('Home', null, editBtn), statusStrip(), grid);
}

// ---------- VOICE CHANGER ----------
function viewChanger() {
  const a = S.audio;
  const p = presetById(S.activePreset);
  const on = a.changerOn;
  const active = E.live ? [...E.live].map((k) => MODULE_NAMES[k]) : [];
  const status = !E.micOn ? 'Microphone off' : E.opts.muted ? 'Muted' : !on ? 'Passing your clean voice' : `Processing: ${p?.name || 'Custom'}${S.voice.pitch ? ` · pitch ${S.voice.pitch > 0 ? '+' : ''}${S.voice.pitch} st` : ''}${active.length ? ' · ' + active.join(', ') : ''}`;

  const hero = h('section', { class: 'panel voice-hero' + (on && E.micOn ? ' active' : '') },
    h('div', { class: 'hero-left' },
      h('button', { type: 'button', class: 'power' + (on ? ' on' : ''), 'aria-pressed': String(on), onclick: act.toggleChanger, title: 'Voice changer on/off (' + (showKey(S.hotkeys.toggleChanger) || 'no key') + ')' },
        h('span', { class: 'power-ring' }, icon('bolt')), h('span', {}, h('b', {}, on ? 'ON' : 'OFF'), h('small', {}, 'Voice changer'))),
      h('button', { type: 'button', class: 'mic-orb' + (E.micOn ? ' on' : ''), onclick: act.toggleMic, 'aria-label': E.micOn ? 'Turn microphone off' : 'Turn microphone on', title: E.micOn ? 'Microphone is on' : 'Start microphone' }, icon(E.micOn ? 'mic' : 'micOff')),
      h('div', { class: 'hero-text' },
        h('div', { class: 'eyebrow' }, 'Current voice'),
        h('div', { class: 'hero-voice' }, h('span', { 'aria-hidden': 'true' }, p?.icon || '🎛️'), ' ', p?.name || 'Custom', S.edited ? h('span', { class: 'tag' }, 'edited') : null),
        h('div', { class: 'small muted', role: 'status' }, status))),
    h('div', { class: 'hero-viz' }, viz()),
    h('div', { class: 'hero-meters' }, meters()));

  const controls = panel(null, null,
    h('div', { class: 'ctl-grid' },
      vs('pitch', 'Pitch', -12, 12, 0.5, (v) => (v > 0 ? '+' : '') + v + ' st', 'Semitones up or down. Double-click to reset.'),
      slider({ label: 'Effect intensity', value: a.intensity, min: 0, max: 1, step: 0.01, fmt: pctf, onInput: (v) => act.setAudio({ intensity: v }), tip: 'Blend between your normal voice (0%) and the full effect (100%)' }),
      slider({ label: 'Output volume', value: S.voice.volume, min: 0, max: 2, step: 0.01, fmt: pctf, onInput: (v) => act.setVoice({ volume: v }) }),
      slider({ label: 'Mic input', value: a.inputVol, min: 0, max: 3, step: 0.01, fmt: pctf, onInput: (v) => act.setAudio({ inputVol: v }), tip: 'Raise if your mic is quiet, lower if the MIC CLIP light turns red' })),
    h('div', { class: 'row', style: { marginTop: '12px' } },
      toggle('Mute', E.opts.muted, (v) => act.setAudio({ muted: v }, true)),
      toggle('Hear myself', a.monitor, (v) => act.setAudio({ monitor: v }, true), 'Play your changed voice in your headphones. Use headphones to avoid echo.'),
      toggle('Noise gate', a.noiseReduction, (v) => act.setAudio({ noiseReduction: v }), 'Silences quiet background noise between words'),
      toggle('Noise suppression', a.browserNS, (v) => act.setAudio({ browserNS: v }), 'Removes steady noise like fans and keyboards before effects'),
      h('span', { class: 'spacer' }),
      UI.testClip ? btn('Preview voice', () => E.previewVoice(S.voice), { icon: 'headphones', size: 'sm', disabled: E.previewing, title: 'Hear the current voice on your test line, in your headphones only' })
        : btn(UI.recordingTest ? 'Recording… speak now' : 'Record test line', act.recordTestClip, { icon: 'rec', size: 'sm', disabled: UI.recordingTest, title: 'Record 4 seconds once, then preview any voice before using it' })),
    a.monitor ? h('div', { style: { marginTop: '10px', maxWidth: '360px' } }, slider({ label: 'Headphone volume', value: a.monitorVol, min: 0, max: 1.5, step: 0.01, fmt: pctf, onInput: (v) => act.setAudio({ monitorVol: v }) })) : null);

  const mode = panel('Talk mode', null,
    seg([['open', 'Open mic'], ['ptt', 'Push-to-talk'], ['vad', 'Voice activation']], a.mode, (v) => act.setAudio({ mode: v }, true), 'Talk mode'),
    a.mode === 'ptt' ? h('div', { class: 'stack', style: { marginTop: '10px' } },
      h('div', { class: 'row' }, 'Hold key:', hotkeyButton(S.hotkeys.ptt, 'act:ptt', (k) => { S.hotkeys.ptt = k; save(); refresh(); }), holdButton()),
      h('p', { class: 'tiny faint' }, desktop && globalSafe(S.hotkeys.ptt) ? 'In VoxLab, hold the key to talk. In games, Windows only reports key presses, so the key toggles talking.' : 'Hold the key while VoxLab is focused. Use an F-key or numpad key so it also works in games.'))
      : a.mode === 'vad' ? h('div', { style: { marginTop: '10px' } }, slider({ label: 'Voice activation threshold', value: a.vadDb, min: -70, max: -10, step: 1, fmt: (v) => v + ' dB', onInput: (v) => act.setAudio({ vadDb: v }), tip: 'Your voice goes out only when louder than this' }))
        : h('p', { class: 'tiny faint', style: { marginTop: '8px' } }, 'Your voice goes out whenever the microphone is live and not muted.'));

  const filter = UI.voiceFilter || 'all';
  const q = (UI.effSearch || '').toLowerCase();
  let list = allPresets();
  if (filter === 'starred') list = list.filter((x) => S.favPresets.includes(x.id));
  if (filter === 'mine') list = list.filter((x) => !x.builtin);
  if (q) list = list.filter((x) => (x.name + ' ' + (x.desc || '')).toLowerCase().includes(q));
  const search = h('input', { type: 'search', placeholder: 'Search voices', value: UI.effSearch || '', 'aria-label': 'Search voices' });
  search.addEventListener('input', () => { UI.effSearch = search.value; const pos = search.selectionStart; refresh(); const s2 = document.querySelector('input[aria-label="Search voices"]'); s2?.focus(); s2?.setSelectionRange(pos, pos); });
  const picker = h('section', { class: 'panel' },
    h('div', { class: 'panel-head' }, h('h2', {}, 'Voices'), h('span', { class: 'spacer' }), search,
      seg([['all', 'All ' + allPresets().length], ['starred', '★ Starred'], ['mine', 'Mine']], filter, (v) => { UI.voiceFilter = v; refresh(); }, 'Voice filter')),
    list.length ? h('div', { class: 'cards' }, list.map(presetCard)) : empty('No voices match.'),
    h('p', { class: 'tiny faint', style: { marginTop: '10px' } }, `Next / previous voice: ${showKey(S.hotkeys.nextPreset) || 'no key'} / ${showKey(S.hotkeys.prevPreset) || 'no key'}. Headphone button previews a voice on your test line, heard only by you.`));

  const st = (v) => (v > 0 ? '+' : '') + v + ' st';
  const advanced = h('details', { class: 'panel adv', open: UI.advOpen || null, ontoggle: (e) => (UI.advOpen = e.target.open) },
    h('summary', {}, h('h2', {}, 'Advanced effects'), h('span', { class: 'small muted' }, 'Fine-tune the current voice. Everything else is in Voice Studio.')),
    h('div', { class: 'ctl-grid', style: { marginTop: '14px' } },
      vs('formant', 'Formant (voice size)', -12, 12, 0.5, st), vs('ring', 'Robot', 0, 1, 0.01, pctf), vs('bass', 'Bass', -12, 12, 0.5, db), vs('treble', 'Treble', -12, 12, 0.5, db),
      vs('reverb', 'Reverb', 0, 1, 0.01, pctf), vs('echo', 'Echo', 0, 1, 0.01, pctf), vs('distortion', 'Distortion', 0, 1, 0.01, pctf), vs('compression', 'Compression', 0, 1, 0.01, pctf)),
    h('div', { class: 'row', style: { marginTop: '12px' } }, btn('Open Voice Studio', () => go('studio'), { icon: 'sliders', size: 'sm' }), btn('Save as preset', savePresetFromCurrent, { icon: 'plus', size: 'sm' })));

  return h('div', {}, head('Voice Changer', null), hero, h('div', { class: 'cols-2 gap-top' }, controls, mode), h('div', { class: 'gap-top' }, picker), h('div', { class: 'gap-top' }, advanced));
}

function holdButton() {
  const b = h('button', { type: 'button', class: 'btn hold-btn' + (E.opts.pttHeld ? ' held' : ''), 'aria-label': 'Hold to talk' }, 'Hold to talk');
  const on = (e) => { e.preventDefault(); b.setPointerCapture?.(e.pointerId); setPtt(true); };
  const off = () => setPtt(false);
  b.addEventListener('pointerdown', on);
  b.addEventListener('pointerup', off);
  b.addEventListener('pointercancel', off);
  b.addEventListener('keydown', (e) => { if ((e.key === ' ' || e.key === 'Enter') && !e.repeat) { e.preventDefault(); setPtt(true); } });
  b.addEventListener('keyup', (e) => { if (e.key === ' ' || e.key === 'Enter') setPtt(false); });
  return b;
}

function presetCard(p) {
  const fav = S.favPresets.includes(p.id);
  return h('article', { class: 'card' + (S.activePreset === p.id ? ' active' : ''), vars: { '--c': p.color } },
    h('button', { type: 'button', class: 'card-main', onclick: () => act.applyPreset(p.id), 'aria-pressed': String(S.activePreset === p.id), title: 'Use ' + p.name },
      h('span', { class: 'ico', 'aria-hidden': 'true' }, p.icon),
      h('span', { class: 'card-text' }, h('b', {}, p.name, p.private ? ' 🔒' : ''), h('span', { class: 'small muted' }, p.desc || (p.builtin ? '' : 'Your preset')))),
    h('div', { class: 'card-acts' },
      S.presetHotkeys[p.id] ? h('span', { class: 'kbd' }, showKey(S.presetHotkeys[p.id])) : null,
      h('span', { class: 'spacer' }),
      btn('', () => act.previewPreset(p.id), { icon: 'headphones', size: 'sm', kind: 'ghost', aria: 'Preview ' + p.name + ' in headphones', title: 'Preview in your headphones', disabled: E.previewing }),
      btn('', () => { act.applyPreset(p.id, true); go('studio'); }, { icon: 'sliders', size: 'sm', kind: 'ghost', aria: 'Adjust ' + p.name + ' in Voice Studio', title: 'Adjust in Voice Studio' }),
      h('button', { type: 'button', class: 'star-btn', 'aria-pressed': String(fav), 'aria-label': (fav ? 'Unstar ' : 'Star ') + p.name, onclick: () => {
        S.favPresets = fav ? S.favPresets.filter((x) => x !== p.id) : [...S.favPresets, p.id]; save(); refresh();
      } }, '★')));
}

// ---------- VOICE STUDIO ----------
function vs(key, label, min, max, step, fmt, tip) {
  const el = slider({ label, value: S.voice[key], min, max, step, fmt, tip, onInput: (v) => { act.setVoice({ [key]: v }); updateChain(); } });
  el.querySelector('input').dataset.def = DEFAULT_VOICE[key];
  return el;
}
function chainList() {
  const order = S.voice.order;
  return h('div', { class: 'chain', id: 'chainList' }, h('div', { class: 'chain-item' }, h('span', { class: 'n' }, '•'), 'Pitch, robot, whisper, retro (always first)'),
    order.map((k, i) => h('div', { class: 'chain-item' + (moduleActive(k, S.voice) ? '' : ' off') },
      h('span', { class: 'n' }, i + 1), h('span', { class: 'spacer' }, MODULE_NAMES[k], moduleActive(k, S.voice) ? '' : ' (off)'),
      btn('', () => { const o = [...order]; [o[i - 1], o[i]] = [o[i], o[i - 1]]; act.setVoice({ order: o }); refresh(); }, { icon: 'up', size: 'sm', aria: 'Move ' + MODULE_NAMES[k] + ' earlier', disabled: i === 0 }),
      btn('', () => { const o = [...order]; [o[i + 1], o[i]] = [o[i], o[i + 1]]; act.setVoice({ order: o }); refresh(); }, { icon: 'down', size: 'sm', aria: 'Move ' + MODULE_NAMES[k] + ' later', disabled: i === order.length - 1 }))));
}
function updateChain() { const el = document.getElementById('chainList'); if (el) el.replaceWith(chainList()); }

function viewStudio() {
  const p = presetById(S.activePreset);
  const ab = S.abSlots;
  const custom = S.presets.find((x) => x.id === S.activePreset) || UI.privatePresets.find((x) => x.id === S.activePreset);
  const top = h('div', { class: 'row' },
    select('Start from', allPresets().map((x) => [x.id, x.icon + ' ' + x.name]), S.activePreset, (v) => act.applyPreset(v, true), { bare: true }),
    btn('Reset', () => act.applyPreset(S.activePreset, true), { icon: 'restart', kind: 'ghost', title: 'Undo your changes to this voice' }),
    h('span', { class: 'top-sep' }),
    btn('Store A', () => { ab.A = cloneVoice(S.voice); save(); toast('Stored as A'); refresh(); }, { size: 'sm' }),
    btn('Store B', () => { ab.B = cloneVoice(S.voice); save(); toast('Stored as B'); refresh(); }, { size: 'sm' }),
    btn('Hear A', () => { S.voice = cloneVoice(ab.A); E.applyVoice(S.voice); S.edited = true; save(); refresh(); }, { size: 'sm', disabled: !ab.A, title: 'Switch to version A' }),
    btn('Hear B', () => { S.voice = cloneVoice(ab.B); E.applyVoice(S.voice); S.edited = true; save(); refresh(); }, { size: 'sm', disabled: !ab.B, title: 'Switch to version B' }),
    h('span', { class: 'spacer' }),
    custom ? btn('Update "' + custom.name + '"', async () => { custom.voice = cloneVoice(S.voice); S.edited = false; if (custom.private) await savePrivatePresets(); save(); toast('Preset updated'); refresh(); }, { icon: 'check' }) : null,
    btn('Save as new preset', () => savePresetFromCurrent(), { icon: 'plus', kind: 'primary' }),
    btn('', () => exportPresets([{ name: (p?.name || 'Voice') + (S.edited ? ' (edited)' : ''), desc: p?.desc || '', icon: p?.icon || '🎛️', color: p?.color || '#8b5cf6', voice: S.voice }], 'voice'), { icon: 'download', aria: 'Export this voice as a file', title: 'Export this voice as a file' }));

  const sec = (title, ...kids) => h('section', { class: 'panel' }, h('h2', { style: { marginBottom: '10px' } }, title), h('div', { class: 'stack' }, ...kids));
  const st = (v) => (v > 0 ? '+' : '') + v + ' st';
  const left = h('div', { class: 'stack' },
    sec('Pitch & character',
      vs('pitch', 'Pitch', -12, 12, 0.5, st, 'Semitones up or down. Double-click to reset.'),
      vs('formant', 'Formant (voice size)', -12, 12, 0.5, st, 'Moves the resonances of your voice: lower sounds bigger, higher sounds smaller'),
      vs('ring', 'Robot', 0, 1, 0.01, pctf, 'Metallic ring modulation'),
      adv() ? vs('ringFreq', 'Robot tone', 10, 800, 1, (v) => v + ' Hz') : null,
      vs('whisper', 'Whisper', 0, 1, 0.01, pctf, 'Turns voice into breath'),
      vs('crush', 'Retro (bit crush)', 0, 1, 0.01, pctf, 'Old game console grit')),
    sec('Tone & equalizer',
      vs('bass', 'Bass', -12, 12, 0.5, db), vs('treble', 'Treble', -12, 12, 0.5, db), vs('clarity', 'Voice clarity', 0, 1, 0.01, pctf, 'Adds presence so words cut through'),
      vs('lowCut', 'Low cut', 20, 1500, 10, (v) => (v <= 25 ? 'off' : v + ' Hz'), 'Removes low frequencies (telephone, radio)'),
      vs('highCut', 'High cut', 500, 20000, 100, (v) => (v >= 19000 ? 'off' : (v / 1000).toFixed(1) + ' kHz'), 'Removes high frequencies (muffled, underwater)'),
      adv() ? h('div', { class: 'stack' }, h('div', { class: 'small muted' }, 'Equalizer bands'), EQ_BANDS.map((f, i) => {
        const el = slider({ label: f >= 1000 ? f / 1000 + ' kHz' : f + ' Hz', value: S.voice.eq[i], min: -12, max: 12, step: 0.5, fmt: db, onInput: (v) => { const eq = [...S.voice.eq]; eq[i] = v; act.setVoice({ eq }); updateChain(); } });
        el.querySelector('input').dataset.def = 0;
        return el;
      })) : h('p', { class: 'tiny faint' }, 'Switch to Advanced mode in Settings for a 5-band equalizer and more controls.')),
    sec('Space & motion',
      vs('reverb', 'Reverb', 0, 1, 0.01, pctf), vs('reverbSize', 'Room size', 0.3, 8, 0.1, (v) => v.toFixed(1) + ' s'),
      vs('echo', 'Echo', 0, 1, 0.01, pctf), vs('delay', 'Delay time', 0.02, 1.5, 0.01, (v) => Math.round(v * 1000) + ' ms'),
      adv() ? vs('feedback', 'Echo repeats', 0, 0.9, 0.01, pctf) : null,
      vs('chorus', 'Chorus', 0, 1, 0.01, pctf), vs('flanger', 'Flanger', 0, 1, 0.01, pctf)),
    sec('Dynamics & output',
      vs('distortion', 'Distortion', 0, 1, 0.01, pctf), vs('compression', 'Compression', 0, 1, 0.01, pctf, 'Evens out loud and quiet parts'),
      toggle('Noise gate (noise reduction)', S.audio.noiseReduction, (v) => act.setAudio({ noiseReduction: v })),
      vs('volume', 'Volume', 0, 2, 0.01, pctf), vs('balance', 'Stereo balance', -1, 1, 0.01, (v) => (Math.abs(v) < 0.02 ? 'center' : v < 0 ? Math.round(-v * 100) + '% L' : Math.round(v * 100) + '% R'))));
  const right = h('div', { class: 'stack' },
    panel('Live output', E.micOn ? 'Changes play instantly. Turn on Hear myself to listen.' : 'Start the microphone to hear changes live.',
      h('canvas', { class: 'wave', 'data-viz': 'wave', role: 'img', 'aria-label': 'Live output waveform' }), h('div', { style: { height: '10px' } }),
      h('div', { class: 'row' }, E.micOn ? null : btn('Start mic', act.startMic, { kind: 'primary', icon: 'mic' }),
        toggle('Hear myself', S.audio.monitor, (v) => act.setAudio({ monitor: v })),
        UI.testClip ? btn('Preview with test line', () => E.previewVoice(S.voice), { icon: 'headphones', size: 'sm' }) : null)),
    panel('Effect order', 'Effects run top to bottom. Changing the order changes the sound, for example echo before reverb.', chainList()),
    ab.A || ab.B ? panel('A/B compare', 'Store two versions and switch between them to choose.', h('p', { class: 'small muted' }, `A: ${ab.A ? 'stored' : 'empty'} · B: ${ab.B ? 'stored' : 'empty'}`)) : null);
  return h('div', {}, head('Voice Studio', 'Start from any voice and shape it until it sounds right. Every change is live.'), h('div', { class: 'panel', style: { marginBottom: '16px' } }, top), h('div', { class: 'cols-2' }, left, right));
}

async function savePresetFromCurrent() {
  const base = presetById(S.activePreset);
  const name = await promptBox('Save voice preset', 'Name', (base?.name || 'My voice') + (S.edited ? ' 2' : ' copy'));
  if (!name) return;
  const p = { id: uid(), name, desc: 'Based on ' + (base?.name || 'a custom voice'), icon: base?.icon || '🎛️', color: base?.color || '#8b5cf6', folder: S.presetFolders[0] || 'My voices', voice: cloneVoice(S.voice) };
  S.presets.push(p);
  S.activePreset = p.id;
  S.edited = false;
  save(); toast('Saved "' + name + '"'); refresh();
}

// ---------- SOUNDBOARD ----------
function matches(s, q) { return (s.name + ' ' + s.category + ' ' + (s.tags || []).join(' ') + ' ' + (s.desc || '')).toLowerCase().includes(q); }

function viewBoard() {
  const page = curPage();
  const q = UI.search.trim().toLowerCase();
  const filtering = q || UI.filter !== 'all' || UI.cat;
  let list;
  if (!filtering) list = page.sounds.map((id) => S.sounds[id]).filter(Boolean);
  else {
    list = Object.values(S.sounds).filter((s) => (!q || matches(s, q)) && (!UI.cat || s.category === UI.cat));
    if (UI.filter === 'fav') list = list.filter((s) => s.favorite);
    if (UI.filter === 'recent') list = list.filter((s) => s.lastPlayed).sort((a, b) => b.lastPlayed - a.lastPlayed).slice(0, 24);
    if (UI.filter === 'most') list = list.filter((s) => s.plays).sort((a, b) => b.plays - a.plays).slice(0, 24);
  }
  const tabs = h('div', { class: 'page-tabs', role: 'tablist', 'aria-label': 'Soundboard pages' },
    S.pages.map((p) => h('button', { type: 'button', role: 'tab', class: 'page-tab', 'aria-selected': String(p.id === page.id), onclick: () => act.setPage(p.id),
      oncontextmenu: (e) => { e.preventDefault(); pageMenu(p, e.clientX, e.clientY); } }, p.name, h('span', { class: 'faint tiny' }, ' ' + p.sounds.length))),
    btn('', addPage, { icon: 'plus', size: 'sm', kind: 'ghost', aria: 'Add page' }),
    btn('', (e) => { const r = e.currentTarget.getBoundingClientRect(); pageMenu(page, r.left, r.bottom); }, { icon: 'edit', size: 'sm', kind: 'ghost', aria: 'Page options' }));

  const search = h('input', { type: 'search', placeholder: 'Search all sounds: name, category, tag', value: UI.search, 'aria-label': 'Search sounds', style: { width: '260px' } });
  search.addEventListener('input', () => { UI.search = search.value; const pos = search.selectionStart; refresh(); const s2 = document.querySelector('input[aria-label="Search sounds"]'); s2?.focus(); s2?.setSelectionRange(pos, pos); });
  search.addEventListener('keydown', (e) => { if (e.key === 'ArrowDown') { e.preventDefault(); document.querySelector('.board .pad')?.focus(); } if (e.key === 'Enter' && list[0]) act.padPress(list[0].id); });

  const toolbar = h('div', { class: 'row', style: { margin: '12px 0' } },
    search,
    seg([['all', 'All'], ['fav', '★ Favorites'], ['recent', 'Recent'], ['most', 'Most used']], UI.filter, (v) => { UI.filter = v; refresh(); }, 'Filter'),
    select('Category', [['', 'All categories'], ...S.categories.map((c) => [c, c])], UI.cat || '', (v) => { UI.cat = v; refresh(); }, { bare: true }),
    h('span', { class: 'spacer' }),
    seg([['s', 'S'], ['m', 'M'], ['l', 'L']], page.size || 'm', (v) => { page.size = v; save(); refresh(); }, 'Button size'),
    btn(UI.boardEdit ? 'Done' : 'Arrange', () => { UI.boardEdit = !UI.boardEdit; refresh(); }, { icon: UI.boardEdit ? 'check' : 'edit', kind: UI.boardEdit ? 'primary' : '', title: 'Drag buttons to rearrange them' }));
  const actions = h('div', { class: 'row', style: { marginBottom: '14px' } },
    btn('Import sounds', () => pickFiles('audio/*,.mp3,.wav,.ogg,.flac,.m4a,.aac,.opus,.webm').then(importFiles), { icon: 'upload', kind: 'primary' }),
    btn('From library', () => go('library'), { icon: 'library' }),
    btn('New sequence', () => editSequence(null), { icon: 'list' }),
    btn('Random', act.random, { icon: 'shuffle', title: 'Play a random sound from this page' }),
    btn('Stop all', act.stopAll, { icon: 'stop', kind: 'danger' }),
    h('span', { class: 'spacer' }),
    h('div', { style: { width: '200px' } }, slider({ label: 'Soundboard volume', value: S.audio.boardVol, min: 0, max: 1.5, step: 0.01, fmt: pctf, onInput: (v) => act.setAudio({ boardVol: v }) })),
    toggle('Hear in headphones', S.audio.boardMonitor, (v) => act.setAudio({ boardMonitor: v }), 'When Send to and Headphones are different devices, also play sounds in your headphones'));

  const board = h('div', { class: 'board' + (UI.boardEdit ? ' editing' : ''), 'data-size': page.size || 'm' },
    list.map((s) => makePad(s, { draggable: UI.boardEdit && !filtering })));
  board.addEventListener('keydown', (e) => {
    if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(e.key)) return;
    const pads = [...board.querySelectorAll('.pad')], i = pads.indexOf(document.activeElement);
    if (i < 0) return;
    const cols = Math.max(1, Math.round(board.clientWidth / pads[0].offsetWidth));
    const j = { ArrowLeft: i - 1, ArrowRight: i + 1, ArrowUp: i - cols, ArrowDown: i + cols }[e.key];
    if (pads[j]) { e.preventDefault(); pads[j].focus(); }
  });

  const seqs = panelX('Sequences', 'Play several sounds in order with pauses between them.', btn('New', () => editSequence(null), { icon: 'plus', size: 'sm' }),
    S.sequences.length ? h('div', { class: 'list' }, S.sequences.map((q2) => h('div', { class: 'item' },
      h('span', { class: 'ico' }, '⛓️'), h('div', { class: 'grow' }, h('div', { class: 'title' }, q2.name), h('div', { class: 'tiny muted' }, q2.steps.map((st) => S.sounds[st.sound]?.name).filter(Boolean).join(' → ') || 'Empty')),
      q2.hotkey ? h('span', { class: 'kbd' }, showKey(q2.hotkey)) : null,
      btn('', () => act.playSequence(q2.id), { icon: 'play', size: 'sm', aria: 'Play sequence ' + q2.name }),
      btn('', () => editSequence(q2.id), { icon: 'edit', size: 'sm', aria: 'Edit sequence ' + q2.name }),
      btn('', async () => { if (await confirmBox('Delete sequence', 'Delete "' + q2.name + '"?', 'Delete', true)) { S.sequences = S.sequences.filter((x) => x !== q2); save(); registerHotkeys(); refresh(); } }, { icon: 'trash', size: 'sm', kind: 'danger', aria: 'Delete sequence ' + q2.name }))))
      : h('p', { class: 'muted small' }, 'No sequences yet. Example: drum roll, then ta-da, then applause on one key.'));

  const wrap = h('div', {},
    head('Soundboard', filtering ? `${list.length} matching sound${list.length === 1 ? '' : 's'} across all pages` : 'Click a button to play. Right-click for more. Drop audio files anywhere to import.'),
    tabs, toolbar, actions,
    list.length ? board : empty(filtering ? 'No sounds match.' : 'This page is empty. Import your own files or add sounds from the library.'),
    h('div', { style: { height: '18px' } }), seqs);
  return wrap;
}

function pageMenu(p, x, y) {
  menu(x, y, [
    { label: 'Rename page', icon: 'edit', onClick: async () => { const n = await promptBox('Rename page', 'Page name', p.name); if (n) { p.name = n; save(); refresh(); } } },
    { label: 'Duplicate page', icon: 'copy', onClick: () => { const np = { ...structuredClone(p), id: uid(), name: p.name + ' copy' }; S.pages.push(np); S.activePage = np.id; save(); refresh(); } },
    S.pages.length > 1 ? { label: 'Delete page', icon: 'trash', danger: true, onClick: async () => {
      if (!(await confirmBox('Delete page', `Delete the page "${p.name}"? Sounds that are on other pages stay there.`, 'Delete', true))) return;
      S.pages = S.pages.filter((x2) => x2 !== p);
      for (const id of p.sounds) if (!S.pages.some((pg) => pg.sounds.includes(id))) { const s = S.sounds[id]; if (s?.source.type === 'file') blobs.del(s.source.blobId).catch(() => {}); delete S.sounds[id]; }
      S.activePage = S.pages[0].id; save(); registerHotkeys(); refresh();
    } } : null,
  ].filter(Boolean));
}

async function addPage() {
  const name = await promptBox('New soundboard page', 'Page name', 'Page ' + (S.pages.length + 1));
  if (!name) return;
  const p = { id: uid(), name, size: 'm', sounds: [] };
  S.pages.push(p); S.activePage = p.id; save(); refresh();
}

export async function importFiles(files) {
  const okExt = /\.(mp3|wav|ogg|oga|flac|m4a|aac|opus|webm|weba)$/i;
  let added = 0;
  for (const f of files) {
    if (!f.type.startsWith('audio/') && !okExt.test(f.name)) { toast(`"${f.name}" is not an audio file.`, 'error'); continue; }
    const blobId = uid();
    try {
      const buf = await E.decode(f);
      await blobs.put(blobId, f);
      const s = {
        id: uid(), name: f.name.replace(/\.[^.]+$/, '').slice(0, 40), icon: '🎵', color: PALETTE[Math.floor(Math.random() * PALETTE.length)], category: 'Custom', tags: [], desc: '',
        volume: 1, loop: false, delay: 0, mode: S.settings.newSoundMode, favorite: false, hotkey: '', image: '', source: { type: 'file', blobId },
        duration: buf.duration, size: f.size, format: (f.name.split('.').pop() || '').toUpperCase(), plays: 0, lastPlayed: 0, trimStart: 0, trimEnd: 0,
      };
      E.buffers.set('file:' + blobId, buf);
      S.sounds[s.id] = s;
      curPage().sounds.push(s.id);
      added++;
      if (buf.duration > 20) toast(`"${s.name}" is ${fmtTime(buf.duration)} long. Open Edit to trim it to a short clip.`);
    } catch (err) {
      blobs.del(blobId).catch(() => {});
      toast(`Could not read "${f.name}". The format may not be supported on this computer.`, 'error');
    }
  }
  if (added) { save(); toast(`Imported ${added} sound${added === 1 ? '' : 's'}`); refresh(); }
}

async function shrinkImage(file) {
  const img = new Image();
  img.src = URL.createObjectURL(file);
  await img.decode();
  const c = document.createElement('canvas'), size = 160, r = Math.max(size / img.width, size / img.height);
  c.width = size; c.height = size;
  c.getContext('2d').drawImage(img, (size - img.width * r) / 2, (size - img.height * r) / 2, img.width * r, img.height * r);
  URL.revokeObjectURL(img.src);
  return c.toDataURL('image/webp', 0.85);
}

async function editSound(id) {
  const orig = S.sounds[id];
  if (!orig) return;
  const d = structuredClone(orig);
  let buf = null;
  try { if (!E.ctx) await E.init(); buf = await E.bufferFor(orig); } catch (err) { toast(err.message, 'error'); }
  const dur = buf ? buf.duration : d.duration || 1;
  if (!d.trimEnd) d.trimEnd = dur;
  const preview = h('div', { style: { width: '150px' } });
  const repaint = () => { const p = makePad({ ...d, id: 'preview-' + id }); p.style.pointerEvents = 'none'; preview.replaceChildren(p); };
  repaint();
  const nameIn = h('input', { type: 'text', value: d.name, maxlength: 60, oninput: (e) => { d.name = e.target.value; repaint(); } });
  const iconIn = h('input', { type: 'text', value: d.icon, maxlength: 4, style: { width: '70px' }, 'aria-label': 'Icon (emoji)', oninput: (e) => { d.icon = e.target.value; repaint(); } });
  const swatches = h('div', { class: 'swatches' }, PALETTE.map((c) => h('button', { type: 'button', class: 'swatch', vars: { '--c': c }, 'aria-label': 'Color ' + c, 'aria-pressed': String(d.color === c), onclick: (e) => {
    d.color = c; swatches.querySelectorAll('.swatch').forEach((s) => s.setAttribute('aria-pressed', 'false')); e.currentTarget.setAttribute('aria-pressed', 'true'); repaint();
  } })), h('input', { type: 'color', value: d.color, 'aria-label': 'Custom color', oninput: (e) => { d.color = e.target.value; repaint(); } }));
  const catSel = select('Category', [...S.categories.map((c) => [c, c]), ['__new', '+ New category…']], d.category, async (v) => {
    if (v === '__new') { const n = await promptBox('New category', 'Category name'); if (n && !S.categories.includes(n)) S.categories.push(n); d.category = n || d.category; editSoundRefreshCat(); }
    else d.category = v;
  });
  const catWrap = h('div', {}, catSel);
  function editSoundRefreshCat() { catWrap.replaceChildren(select('Category', [...S.categories.map((c) => [c, c]), ['__new', '+ New category…']], d.category, (v) => (d.category = v))); }

  const canvas = h('canvas', { class: 'wave', role: 'img', 'aria-label': 'Waveform with trim markers' });
  const drawIt = () => drawWave(canvas, buf, d.trimStart, d.trimEnd, getComputedStyle(document.documentElement).getPropertyValue('--accent').trim());
  const trimInfo = h('span', { class: 'small muted' });
  const updTrim = () => { trimInfo.textContent = `Clip: ${fmtDur(d.trimStart)} to ${fmtDur(d.trimEnd)} (${fmtDur(d.trimEnd - d.trimStart)})`; drawIt(); };
  const sStart = slider({ label: 'Start', value: d.trimStart, min: 0, max: dur, step: 0.01, fmt: fmtDur, onInput: (v) => { d.trimStart = Math.min(v, d.trimEnd - 0.05); updTrim(); } });
  const sEnd = slider({ label: 'End', value: d.trimEnd, min: 0, max: dur, step: 0.01, fmt: fmtDur, onInput: (v) => { d.trimEnd = Math.max(v, d.trimStart + 0.05); updTrim(); } });
  const hk = h('div', {}, hotkeyButton(d.hotkey, 'snd:' + id, (k) => { d.hotkey = k; hk.replaceChildren(k ? h('span', { class: 'kbd' }, showKey(k)) : h('span', { class: 'muted small' }, 'No key'), ' ', h('span', { class: 'tiny faint' }, 'saved when you press Save')); }));

  const body = h('div', { class: 'stack' },
    h('div', { class: 'row', style: { alignItems: 'flex-start', gap: '18px' } }, preview,
      h('div', { class: 'stack', style: { flex: 1, minWidth: '240px' } },
        field('Name', nameIn),
        h('div', { class: 'row' }, field('Icon', iconIn), h('div', { class: 'emoji-row', style: { flex: 1 } }, EMOJI.slice(0, 15).map((em) => h('button', { type: 'button', 'aria-label': 'Use ' + em, onclick: () => { d.icon = em; iconIn.value = em; d.image = ''; repaint(); } }, em)))),
        h('div', { class: 'row' }, btn(d.image ? 'Change image' : 'Add image', async () => { const [f] = await pickFiles('image/*', false); if (f) { d.image = await shrinkImage(f); repaint(); } }, { icon: 'upload', size: 'sm' }),
          btn('Remove image', () => { d.image = ''; repaint(); }, { size: 'sm', kind: 'ghost' })))),
    h('div', { class: 'stack' }, h('span', { class: 'small muted' }, 'Color'), swatches),
    h('div', { class: 'cols' }, catWrap,
      field('Tags (comma separated)', h('input', { type: 'text', value: (d.tags || []).join(', '), oninput: (e) => (d.tags = e.target.value.split(',').map((t) => t.trim()).filter(Boolean)) }))),
    field('Description', h('input', { type: 'text', value: d.desc || '', oninput: (e) => (d.desc = e.target.value) })),
    h('div', { class: 'divider' }),
    h('h3', {}, 'Playback'),
    h('div', { class: 'cols' },
      slider({ label: 'Volume', value: d.volume, min: 0, max: 2, step: 0.01, fmt: pctf, onInput: (v) => (d.volume = v) }),
      slider({ label: 'Delay before playing', value: d.delay, min: 0, max: 3000, step: 50, fmt: (v) => v + ' ms', onInput: (v) => (d.delay = v) })),
    h('div', { class: 'row' }, toggle('Loop', d.loop, (v) => (d.loop = v)), h('span', { class: 'spacer' }), h('span', { class: 'small muted' }, 'If it is already playing:'),
      seg([['overlap', 'Overlap'], ['restart', 'Restart'], ['stopOthers', 'Stop other sounds']], d.mode, (v) => (d.mode = v), 'Play mode')),
    h('div', { class: 'row' }, h('span', { class: 'small muted' }, 'Hotkey:'), hk),
    h('div', { class: 'divider' }),
    h('div', { class: 'row' }, h('h3', {}, 'Trim'), h('span', { class: 'spacer' }), trimInfo,
      btn('Preview clip', () => E.play({ ...d, id: 'trimpreview', loop: false, delay: 0 }, { preview: true }), { icon: 'headphones', size: 'sm' }),
      btn('Reset', () => { d.trimStart = 0; d.trimEnd = dur; sStart.querySelector('input').value = 0; sEnd.querySelector('input').value = dur; sStart.querySelector('input').dispatchEvent(new Event('input')); sEnd.querySelector('input').dispatchEvent(new Event('input')); }, { size: 'sm', kind: 'ghost' })),
    canvas, h('div', { class: 'cols' }, sStart, sEnd),
    h('dl', { class: 'kv' }, h('dt', {}, 'Length'), h('dd', {}, fmtDur(dur)), h('dt', {}, 'File'), h('dd', {}, d.source.type === 'synth' ? 'Built-in (generated by VoxLab)' : `${d.format || 'Audio'} · ${fmtSize(d.size || 0)}`),
      buf ? [h('dt', {}, 'Audio'), h('dd', {}, `${buf.sampleRate / 1000} kHz · ${buf.numberOfChannels === 1 ? 'mono' : 'stereo'}`)] : null,
      h('dt', {}, 'Played'), h('dd', {}, (d.plays || 0) + ' times')));

  modal('Edit sound', body, [
    { label: 'Delete', kind: 'danger ghost', icon: 'trash', onClick: () => deleteSound(id) },
    { label: 'Cancel', kind: 'ghost' },
    { label: 'Save', kind: 'primary', onClick: () => {
      if (!d.name.trim()) d.name = 'Untitled';
      if (d.trimEnd >= dur - 0.005 && d.trimStart <= 0.005) { d.trimStart = 0; d.trimEnd = 0; }
      S.sounds[id] = d; save(); registerHotkeys(); refresh();
    } },
  ], { wide: true });
  requestAnimationFrame(updTrim);
}

function editSequence(id) {
  const existing = S.sequences.find((x) => x.id === id);
  const d = existing ? structuredClone(existing) : { id: uid(), name: 'New sequence', steps: [], hotkey: '' };
  const soundOpts = Object.values(S.sounds).map((s) => [s.id, s.icon + ' ' + s.name]);
  if (!d.steps.length && soundOpts.length) d.steps.push({ sound: soundOpts[0][0], gap: 200 });
  const stepsEl = h('div', { class: 'list' });
  const draw = () => stepsEl.replaceChildren(...d.steps.map((st, i) => h('div', { class: 'item' },
    h('span', { class: 'kbd' }, i + 1),
    h('div', { class: 'grow' }, select('Sound', soundOpts, st.sound, (v) => (st.sound = v), { bare: true })),
    h('label', { class: 'row small' }, 'then wait', h('input', { type: 'number', min: 0, max: 10000, step: 50, value: st.gap, style: { width: '90px' }, 'aria-label': 'Pause after step ' + (i + 1) + ' in milliseconds', oninput: (e) => (st.gap = Math.max(0, +e.target.value || 0)) }), 'ms'),
    btn('', () => { d.steps.splice(i, 1); draw(); }, { icon: 'x', size: 'sm', kind: 'ghost', aria: 'Remove step ' + (i + 1) }))));
  draw();
  const hk = h('div', {}, hotkeyButton(d.hotkey, 'seq:' + d.id, (k) => { d.hotkey = k; hk.replaceChildren(k ? h('span', { class: 'kbd' }, showKey(k)) : 'No key'); }));
  modal(existing ? 'Edit sequence' : 'New sequence', h('div', { class: 'stack' },
    field('Name', h('input', { type: 'text', value: d.name, oninput: (e) => (d.name = e.target.value) })),
    stepsEl,
    h('div', { class: 'row' }, btn('Add step', () => { if (soundOpts.length) { d.steps.push({ sound: soundOpts[0][0], gap: 200 }); draw(); } }, { icon: 'plus', size: 'sm' }),
      btn('Test', () => E.playSequence(d.steps, (sid) => S.sounds[sid]), { icon: 'play', size: 'sm' }), h('span', { class: 'spacer' }), 'Hotkey:', hk)),
  [{ label: 'Cancel', kind: 'ghost' }, { label: 'Save', kind: 'primary', onClick: () => {
    if (existing) Object.assign(existing, d); else S.sequences.push(d);
    save(); registerHotkeys(); refresh();
  } }]);
}

// ---------- SOUND LIBRARY ----------
function libSound(l) { return { id: 'lib:' + l.key, name: l.name, source: { type: 'synth', key: l.key }, volume: 1, loop: false, delay: 0, trimStart: 0, trimEnd: 0 }; }

function viewLibrary() {
  const tab = UI.libTab;
  const tabs = seg([['sounds', 'Sounds'], ['voices', 'Recommended voices']], tab, (v) => { UI.libTab = v; refresh(); }, 'Library section');
  if (tab === 'voices') {
    return h('div', {}, head('Sound Library', 'Recommended voice effects to try.', tabs),
      h('div', { class: 'cards' }, allPresets().filter((p) => p.builtin).map(presetCard)));
  }
  const q = (UI.libSearch || '').toLowerCase();
  const target = UI.libTarget && S.pages.some((p) => p.id === UI.libTarget) ? UI.libTarget : S.activePage;
  const targetPage = S.pages.find((p) => p.id === target);
  const onBoard = (key) => targetPage.sounds.some((id) => S.sounds[id]?.source.type === 'synth' && S.sounds[id].source.key === key);
  const cats = ['All', ...new Set(LIBRARY.map((l) => l.category))];
  const list = LIBRARY.filter((l) => (UI.libCat === 'All' || l.category === UI.libCat) && (!q || (l.name + ' ' + l.category + ' ' + l.tags.join(' ') + ' ' + l.desc).toLowerCase().includes(q)));
  const item = (l) => h('div', { class: 'item', vars: { '--c': CAT_COLORS[l.category] } },
    h('span', { class: 'ico', 'aria-hidden': 'true' }, l.icon),
    h('div', { class: 'grow' }, h('div', { class: 'title' }, l.name), h('div', { class: 'tiny muted' }, `${l.category} · ${fmtDur(durationOf(l.key))}${l.loop ? ' · loops' : ''}`),
      h('div', { class: 'small muted' }, l.desc), h('div', { class: 'row', style: { marginTop: '4px', gap: '4px' } }, l.tags.map((t) => h('span', { class: 'tag' }, t)))),
    h('div', { class: 'stack', style: { gap: '6px' } },
      btn('', () => E.play(libSound(l), { preview: true }), { icon: 'headphones', size: 'sm', aria: 'Preview ' + l.name, title: 'Preview in your headphones' }),
      onBoard(l.key) ? h('span', { class: 'tag', title: 'Already on ' + targetPage.name }, '✓ added') : btn('', () => {
        const s = soundFromLibrary(l.key, { mode: S.settings.newSoundMode });
        S.sounds[s.id] = s; targetPage.sounds.push(s.id); save(); toast(`Added "${l.name}" to ${targetPage.name}`); refresh();
      }, { icon: 'plus', size: 'sm', kind: 'primary', aria: 'Add ' + l.name + ' to ' + targetPage.name })));
  const search = h('input', { type: 'search', placeholder: 'Search sounds', value: UI.libSearch || '', 'aria-label': 'Search library', style: { width: '220px' } });
  search.addEventListener('input', () => { UI.libSearch = search.value; const pos = search.selectionStart; refresh(); const s2 = document.querySelector('input[aria-label="Search library"]'); s2?.focus(); s2?.setSelectionRange(pos, pos); });
  return h('div', {},
    head('Sound Library', `${LIBRARY.length} original sounds. Preview first, then add to any page.`, tabs),
    h('div', { class: 'row', style: { marginBottom: '14px' } }, search,
      h('div', { class: 'row' }, cats.map((c) => h('button', { type: 'button', class: 'chip', 'aria-pressed': String(UI.libCat === c), onclick: () => { UI.libCat = c; refresh(); } }, c))),
      h('span', { class: 'spacer' }), select('Add to page', S.pages.map((p) => [p.id, 'Add to: ' + p.name]), target, (v) => { UI.libTarget = v; refresh(); }, { bare: true })),
    !q && UI.libCat === 'All' ? h('div', { style: { marginBottom: '18px' } }, h('h2', { style: { marginBottom: '10px' } }, 'Featured'),
      h('div', { class: 'lib-grid' }, LIBRARY.filter((l) => l.featured).map(item))) : null,
    h('h2', { style: { marginBottom: '10px' } }, UI.libCat === 'All' ? 'All sounds' : UI.libCat),
    list.length ? h('div', { class: 'lib-grid' }, list.map(item)) : empty('No sounds match.'),
    h('p', { class: 'tiny faint', style: { marginTop: '18px' } }, 'License: ' + LICENSE + ' Your own imported files stay private on this computer.'));
}

// ---------- RECORDER ----------
const recAudio = new Audio();
let recUrl = null;

function recorderControls(compact = false) {
  const st = E.recState;
  const src = S.settings.recSource;
  const needsMic = src === 'mic' || src === 'voice';
  const protect = !!(S.vault && S.settings.protectNewRecs);
  const start = () => act.startRecording();
  const stop = () => act.stopRecording();
  const pauseBtn = st === 'recording' ? btn('Pause', () => { E.pauseRecording(); UI.recPauseAt = performance.now(); refresh(); }, { icon: 'pause' })
    : st === 'paused' ? btn('Resume', () => { UI.recPausedFor += performance.now() - UI.recPauseAt; E.resumeRecording(); refresh(); }, { icon: 'play' }) : null;
  return h('div', { class: 'stack' },
    compact ? null : h('div', { class: 'stack' }, h('div', { class: 'small muted' }, 'What to record'),
      seg([['mic', 'Mic (clean)'], ['voice', 'Changed voice'], ['board', 'Soundboard'], ['mix', 'Everything I send']], src, (v) => { S.settings.recSource = v; save(); }, 'Recording source')),
    compact ? null : select('Quality', [[64000, 'Small file (64 kbps)'], [128000, 'Standard (128 kbps)'], [256000, 'High (256 kbps)']].map(([v, t]) => [String(v), t]), String(S.settings.recQuality), (v) => { S.settings.recQuality = +v; save(); }),
    h('div', { class: 'row' },
      st === 'idle' ? btn('Record', start, { icon: 'rec', kind: 'danger solid', size: compact ? '' : 'big' }) : btn('Stop & save', stop, { icon: 'stop', kind: 'primary', size: compact ? '' : 'big' }),
      pauseBtn,
      st !== 'idle' ? h('span', { class: 'rec-pill' }, h('span', { class: 'dot on' }), st === 'paused' ? 'Paused' : 'Recording') : null,
      protect ? h('span', { class: 'chip', title: 'New recordings are encrypted before they are saved' }, '🔒 Encrypted') : null,
      compact ? h('span', { class: 'small muted' }, 'Records: ' + { mic: 'clean mic', voice: 'changed voice', board: 'soundboard', mix: 'everything you send' }[src]) : null));
}

function viewRecorder() {
  const listEl = h('div', { class: 'list' }, h('p', { class: 'muted small' }, 'Loading recordings…'));
  const fill = (recs) => {
    const shown = recs.filter((r) => UI.recFolder === 'All' || r.folder === UI.recFolder || r.locked);
    listEl.replaceChildren(...(shown.length ? shown.map(recItem) : [h('p', { class: 'muted small' }, 'No recordings here yet.')]));
  };
  (cachedRecs() ? Promise.resolve(cachedRecs()) : loadRecs()).then(fill).catch((err) => listEl.replaceChildren(h('p', {}, 'Could not load recordings: ' + err.message)));
  const folders = h('div', { class: 'row' }, ['All', ...S.recFolders].map((f) => h('button', { type: 'button', class: 'chip', 'aria-pressed': String(UI.recFolder === f), onclick: () => { UI.recFolder = f; refresh(); } }, f)),
    btn('', async () => { const n = await promptBox('New folder', 'Folder name'); if (n && !S.recFolders.includes(n)) { S.recFolders.push(n); save(); refresh(); } }, { icon: 'plus', size: 'sm', kind: 'ghost', aria: 'New folder' }));
  const vaultBar = S.vault ? h('div', { class: 'row', style: { marginBottom: '10px' } }, h('span', { class: 'chip' + (vault.unlocked ? ' on' : '') }, vault.unlocked ? '🔓 Vault unlocked' : '🔒 Vault locked'),
    vault.unlocked ? btn('Lock', lockVault, { size: 'sm' }) : btn('Unlock', ensureUnlocked, { size: 'sm' })) : null;
  return h('div', {}, head('Recorder', 'Record your mic, your changed voice or the soundboard. Recordings stay on this computer.'),
    h('div', { class: 'cols-2' },
      panel('New recording', 'VoxLab only records while the red light is on, and only after you press Record.', recorderControls(), h('div', { class: 'divider' }), meters()),
      panelX('Recordings', null, null, vaultBar, folders, h('div', { style: { height: '10px' } }), listEl)));
}

function recItem(r) {
  if (r.locked) {
    return h('div', { class: 'item' }, h('span', { class: 'ico', 'aria-hidden': 'true' }, '🔒'),
      h('div', { class: 'grow' }, h('div', { class: 'title' }, r.name), h('div', { class: 'tiny muted' }, `${fmtSize(r.size || 0)} · encrypted · unlock the vault to open`)),
      btn('Unlock', ensureUnlocked, { size: 'sm' }),
      btn('', async () => { if (await confirmBox('Delete recording', 'Permanently delete this protected recording?', 'Delete', true)) { await recordings.del(r.id); dropRecCache(); refresh(); } }, { icon: 'trash', size: 'sm', kind: 'danger', aria: 'Delete protected recording' }));
  }
  const playing = recAudio.dataset.id === r.id && !recAudio.paused;
  return h('div', { class: 'item' },
    btn('', async () => {
      if (playing) { recAudio.pause(); refresh(); return; }
      try {
        if (recUrl) URL.revokeObjectURL(recUrl);
        recUrl = URL.createObjectURL(await recBlob(r)); recAudio.src = recUrl; recAudio.dataset.id = r.id;
        try { if (recAudio.setSinkId) await recAudio.setSinkId(S.devices.monitor !== 'default' ? S.devices.monitor : ''); } catch {}
        recAudio.onended = () => { URL.revokeObjectURL(recUrl); recUrl = null; refresh(); };
        await recAudio.play(); refresh();
      } catch (err) { toast(err.message, 'error'); }
    }, { icon: playing ? 'pause' : 'play', aria: (playing ? 'Pause ' : 'Play ') + r.name }),
    h('div', { class: 'grow' }, h('div', { class: 'title' }, (r.protected ? '🔒 ' : '') + r.name),
      h('div', { class: 'tiny muted' }, `${fmtTime(r.duration)} · ${fmtSize(r.size)} · ${new Date(r.created).toLocaleString()} · ${{ mic: 'clean mic', voice: 'changed voice', board: 'soundboard', mix: 'everything' }[r.source] || ''}`)),
    select('Folder', S.recFolders.map((f) => [f, f]), r.folder, async (v) => { r.folder = v; await saveRec(r); dropRecCache(); refresh(); }, { bare: true }),
    btn('', (e) => { const rc = e.currentTarget.getBoundingClientRect(); recMenu(r, rc.left, rc.bottom); }, { icon: 'edit', size: 'sm', aria: 'More for ' + r.name }));
}

function recMenu(r, x, y) {
  const ext = r.type.includes('ogg') ? 'ogg' : r.type.includes('mp4') ? 'm4a' : r.type.includes('wav') ? 'wav' : 'webm';
  const safe = async (fn) => { try { await fn(); } catch (err) { toast(err.message, 'error'); } };
  menu(x, y, [
    { label: 'Rename', icon: 'edit', onClick: () => safe(async () => { const n = await promptBox('Rename recording', 'Name', r.name); if (n) { r.name = n; await saveRec(r); dropRecCache(); refresh(); } }) },
    { label: 'Trim', icon: 'scissors', onClick: () => safe(() => trimRecording(r)) },
    { label: `Export (${ext.toUpperCase()})`, icon: 'download', onClick: () => safe(async () => download(await recBlob(r), safeName(r.name) + '.' + ext)) },
    { label: 'Export as WAV', icon: 'download', onClick: () => safe(async () => { const b = await E.decode(await recBlob(r)); download(encodeWav(b), safeName(r.name) + '.wav'); }) },
    { label: 'Add to soundboard', icon: 'grid', onClick: () => safe(async () => {
      if (r.protected && !(await confirmBox('Add to soundboard', 'The soundboard copy will not be encrypted. Continue?', 'Add'))) return;
      const blob = await recBlob(r);
      const blobId = uid(); await blobs.put(blobId, blob);
      const s = { id: uid(), name: r.name.slice(0, 40), icon: '🎙️', color: '#f43f5e', category: 'Custom', tags: ['recording'], desc: '', volume: 1, loop: false, delay: 0, mode: S.settings.newSoundMode, favorite: false, hotkey: '', image: '', source: { type: 'file', blobId }, duration: r.duration, size: blob.size, format: ext.toUpperCase(), plays: 0, lastPlayed: 0, trimStart: 0, trimEnd: 0 };
      S.sounds[s.id] = s; curPage().sounds.push(s.id); save(); toast('Added to ' + curPage().name);
    }) },
    r.protected
      ? { label: 'Remove protection', icon: 'lock', onClick: () => safe(async () => { await unprotectRec(r); dropRecCache(); toast('Protection removed.'); refresh(); }) }
      : { label: 'Protect with vault', icon: 'lock', onClick: () => safe(async () => { if (!(await ensureUnlocked())) return; await protectRec(r); dropRecCache(); toast('Recording encrypted.'); refresh(); }) },
    '-',
    { label: 'Delete', icon: 'trash', danger: true, onClick: () => safe(async () => { if (await confirmBox('Delete recording', `Delete "${r.name}"? This can't be undone.`, 'Delete', true)) { await recordings.del(r.id); dropRecCache(); refresh(); } }) },
  ]);
}
const safeName = (n) => n.replace(/[\\/:*?"<>|]+/g, '-').slice(0, 80);

async function trimRecording(r) {
  let buf;
  try { buf = await E.decode(await recBlob(r)); } catch (err) { toast('Could not open this recording: ' + err.message, 'error'); return; }
  const key = 'rec-' + r.id;
  E.buffers.set('file:' + key, buf);
  const t = { start: 0, end: buf.duration };
  const canvas = h('canvas', { class: 'wave', role: 'img', 'aria-label': 'Recording waveform' });
  const info = h('span', { class: 'small muted' });
  const redraw = () => { drawWave(canvas, buf, t.start, t.end, getComputedStyle(document.documentElement).getPropertyValue('--accent').trim()); info.textContent = `${fmtDur(t.start)} to ${fmtDur(t.end)} (${fmtDur(t.end - t.start)})`; };
  const finish = async (asCopy) => {
    const wav = encodeWav(buf, t.start, t.end);
    const rec = asCopy ? { ...r, id: uid(), name: r.name + ' (trimmed)', created: Date.now() } : r;
    Object.assign(rec, { type: 'audio/wav', size: wav.size, duration: t.end - t.start });
    try { await saveRec(rec, wav); toast(asCopy ? 'Saved trimmed copy' : 'Recording trimmed'); } catch (err) { toast(err.message, 'error'); }
    E.buffers.delete('file:' + key);
    dropRecCache(); refresh();
  };
  modal('Trim recording', h('div', { class: 'stack' }, canvas,
    h('div', { class: 'cols' },
      slider({ label: 'Start', value: 0, min: 0, max: buf.duration, step: 0.01, fmt: fmtDur, onInput: (v) => { t.start = Math.min(v, t.end - 0.05); redraw(); } }),
      slider({ label: 'End', value: buf.duration, min: 0, max: buf.duration, step: 0.01, fmt: fmtDur, onInput: (v) => { t.end = Math.max(v, t.start + 0.05); redraw(); } })),
    h('div', { class: 'row' }, info, h('span', { class: 'spacer' }),
      btn('Preview', () => E.play({ id: 'rectrim', name: r.name, source: { type: 'file', blobId: key }, volume: 1, trimStart: t.start, trimEnd: t.end }, { preview: true }), { icon: 'headphones', size: 'sm' }))),
  [{ label: 'Cancel', kind: 'ghost', onClick: () => E.buffers.delete('file:' + key) }, { label: 'Save as copy', onClick: () => finish(true) }, { label: 'Trim', kind: 'primary', icon: 'scissors', onClick: () => finish(false) }], { wide: true });
  requestAnimationFrame(redraw);
}

// ---------- PRESETS & PROFILES ----------
function sanitizeVoice(v) {
  const out = {};
  for (const [k, def] of Object.entries(DEFAULT_VOICE)) {
    const x = v?.[k];
    if (k === 'eq') out.eq = Array.isArray(x) && x.length === 5 && x.every((n) => Number.isFinite(n)) ? x.map((n) => Math.max(-12, Math.min(12, n))) : [...def];
    else if (k === 'order') out.order = Array.isArray(x) ? x : [...def];
    else out[k] = Number.isFinite(x) ? x : def;
  }
  return cloneVoice(out);
}

function exportPresets(list, name = 'voxlab-presets') {
  const data = { type: 'voxlab-preset', version: 1, presets: list.map(({ name: n, desc, icon: ic, color, folder, voice }) => ({ name: n, desc, icon: ic, color, folder, voice })) };
  download(new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' }), safeName(name) + '.voxpreset');
}

async function importPresets() {
  const files = await pickFiles('.voxpreset,.json,application/json');
  let n = 0;
  for (const f of files) {
    try {
      const data = JSON.parse(await f.text());
      if (data.type !== 'voxlab-preset' || !Array.isArray(data.presets)) throw new Error('not a VoxLab preset file');
      for (const p of data.presets) {
        S.presets.push({ id: uid(), name: String(p.name || 'Imported voice').slice(0, 60), desc: String(p.desc || '').slice(0, 200), icon: String(p.icon || '🎛️').slice(0, 4), color: /^#[0-9a-f]{6}$/i.test(p.color) ? p.color : '#8b5cf6', folder: String(p.folder || S.presetFolders[0]), voice: sanitizeVoice(p.voice) });
        if (p.folder && !S.presetFolders.includes(String(p.folder))) S.presetFolders.push(String(p.folder));
        n++;
      }
    } catch (err) { toast(`Could not import "${f.name}": ${err.message}`, 'error'); }
  }
  if (n) { save(); toast(`Imported ${n} preset${n === 1 ? '' : 's'}`); refresh(); }
}

function editPreset(p) {
  const d = { ...p };
  const sw = h('div', { class: 'swatches' }, PALETTE.map((c) => h('button', { type: 'button', class: 'swatch', vars: { '--c': c }, 'aria-label': 'Color ' + c, 'aria-pressed': String(d.color === c), onclick: (e) => { d.color = c; sw.querySelectorAll('.swatch').forEach((s) => s.setAttribute('aria-pressed', 'false')); e.currentTarget.setAttribute('aria-pressed', 'true'); } })));
  const hk = h('div', {}, hotkeyButton(S.presetHotkeys[p.id], 'pre:' + p.id, (k) => { d._hotkey = k; hk.replaceChildren(k ? h('span', { class: 'kbd' }, showKey(k)) : 'No key'); }));
  modal('Edit preset', h('div', { class: 'stack' },
    field('Name', h('input', { type: 'text', value: d.name, oninput: (e) => (d.name = e.target.value) })),
    field('Description', h('input', { type: 'text', value: d.desc || '', oninput: (e) => (d.desc = e.target.value) })),
    h('div', { class: 'row' }, field('Icon', h('input', { type: 'text', value: d.icon, maxlength: 4, style: { width: '80px' }, oninput: (e) => (d.icon = e.target.value) })),
      select('Folder', [...S.presetFolders.map((f) => [f, f])], d.folder || S.presetFolders[0], (v) => (d.folder = v))),
    h('div', { class: 'stack' }, h('span', { class: 'small muted' }, 'Color'), sw),
    h('div', { class: 'row' }, h('span', { class: 'small muted' }, 'Hotkey:'), hk)),
  [{ label: 'Cancel', kind: 'ghost' }, { label: 'Save', kind: 'primary', onClick: async () => {
    const target = S.presets.find((x) => x.id === p.id) || UI.privatePresets.find((x) => x.id === p.id);
    Object.assign(target, { name: d.name || 'Untitled', desc: d.desc, icon: d.icon || '🎛️', color: d.color, folder: d.folder });
    if (d._hotkey !== undefined) { if (d._hotkey) S.presetHotkeys[p.id] = d._hotkey; else delete S.presetHotkeys[p.id]; }
    if (target.private) await savePrivatePresets();
    save(); registerHotkeys(); refresh();
  } }]);
}

async function saveProfile() {
  const name = await promptBox('Save audio profile', 'Profile name (for example Gaming, Streaming, Recording)', 'My setup');
  if (!name) return;
  S.profiles.push({ id: uid(), name, icon: '🎛️', snapshot: act.snapshot() });
  save(); toast('Profile saved'); refresh();
}

function viewPresets() {
  const folder = UI.presetFolder;
  const mine = S.presets.filter((p) => folder === 'All' || p.folder === folder);
  const presetRow = (p) => h('div', { class: 'item', vars: { '--c': p.color } },
    h('span', { class: 'ico', 'aria-hidden': 'true' }, p.icon),
    h('div', { class: 'grow' }, h('div', { class: 'title' }, p.name, S.activePreset === p.id ? h('span', { class: 'badge', style: { marginLeft: '8px' } }, 'IN USE') : null),
      h('div', { class: 'tiny muted' }, (p.private ? '🔒 encrypted · ' : '') + (p.desc || '') + (p.folder ? ' · ' + p.folder : ''))),
    S.presetHotkeys[p.id] ? h('span', { class: 'kbd' }, showKey(S.presetHotkeys[p.id])) : null,
    h('button', { type: 'button', class: 'star-btn', 'aria-pressed': String(S.favPresets.includes(p.id)), 'aria-label': 'Favorite ' + p.name, onclick: () => { S.favPresets = S.favPresets.includes(p.id) ? S.favPresets.filter((x) => x !== p.id) : [...S.favPresets, p.id]; save(); refresh(); } }, '★'),
    btn('Use', () => act.applyPreset(p.id), { size: 'sm', kind: 'primary' }),
    btn('', () => act.previewPreset(p.id), { icon: 'headphones', size: 'sm', aria: 'Preview ' + p.name }),
    btn('', (e) => { const r = e.currentTarget.getBoundingClientRect(); menu(r.left, r.bottom, [
      { label: 'Edit details', icon: 'edit', onClick: () => editPreset(p) },
      { label: 'Adjust sound in Studio', icon: 'sliders', onClick: () => { act.applyPreset(p.id, true); go('studio'); } },
      { label: 'Duplicate', icon: 'copy', onClick: () => { const { private: _p, ...data } = structuredClone(p); S.presets.push({ ...data, id: uid(), name: p.name + ' copy' }); save(); refresh(); } },
      p.private ? { label: 'Remove encryption', icon: 'lock', onClick: () => makePresetPublic(p.id) } : { label: 'Make private (encrypt)', icon: 'lock', onClick: () => makePresetPrivate(p.id) },
      { label: 'Export', icon: 'download', onClick: () => exportPresets([p], p.name) },
      '-',
      { label: 'Delete', icon: 'trash', danger: true, onClick: async () => { if (await confirmBox('Delete preset', `Delete "${p.name}"?`, 'Delete', true)) { S.presets = S.presets.filter((x) => x.id !== p.id); if (p.private) { UI.privatePresets = UI.privatePresets.filter((x) => x.id !== p.id); await savePrivatePresets(); } S.favPresets = S.favPresets.filter((x) => x !== p.id); delete S.presetHotkeys[p.id]; if (S.activePreset === p.id) act.applyPreset('natural', true); save(); registerHotkeys(); refresh(); } } },
    ]); }, { icon: 'edit', size: 'sm', aria: 'More for ' + p.name }));

  const folders = h('div', { class: 'row', style: { marginBottom: '10px' } }, ['All', ...S.presetFolders].map((f) => h('button', { type: 'button', class: 'chip', 'aria-pressed': String(folder === f), onclick: () => { UI.presetFolder = f; refresh(); } }, f)),
    btn('', async () => { const n = await promptBox('New folder', 'Folder name'); if (n && !S.presetFolders.includes(n)) { S.presetFolders.push(n); save(); refresh(); } }, { icon: 'plus', size: 'sm', kind: 'ghost', aria: 'New folder' }));

  const presets = panelX('My voice presets', 'Your own voices. Make one by adjusting a voice in Voice Studio.',
    h('div', { class: 'row' }, btn('Save current voice', savePresetFromCurrent, { icon: 'plus', size: 'sm', kind: 'primary' }), btn('Import', importPresets, { icon: 'upload', size: 'sm' }),
      btn('Export all', () => (S.presets.length ? exportPresets(S.presets) : toast('No presets to export yet.')), { icon: 'download', size: 'sm' })),
    folders,
    mine.length ? h('div', { class: 'list' }, mine.map(presetRow)) : h('p', { class: 'muted small' }, 'No presets here yet. Change a voice in Voice Studio, then press Save as new preset.'),
    h('div', { class: 'divider', style: { margin: '14px 0' } }),
    h('div', { class: 'row', style: { marginBottom: '8px' } }, h('h3', {}, '🔒 Private presets'), h('span', { class: 'spacer' }),
      S.vault && !vault.unlocked ? btn('Unlock vault', ensureUnlocked, { size: 'sm' }) : null, vault.unlocked ? btn('Lock', lockVault, { size: 'sm' }) : null),
    !S.vault ? h('p', { class: 'muted small' }, 'Encrypt presets you want to keep private. Set up the vault in Privacy & Security, then choose "Make private" in a preset\'s menu.')
      : !vault.unlocked ? h('p', { class: 'muted small' }, `${(S.vaultPresets || []).length} private preset${(S.vaultPresets || []).length === 1 ? '' : 's'}, encrypted. Unlock to use them.`)
        : UI.privatePresets.length ? h('div', { class: 'list' }, UI.privatePresets.map((p) => presetRow({ ...p, private: true }))) : h('p', { class: 'muted small' }, 'None yet. Choose "Make private" in a preset\'s menu.'),
    vault.unlocked && UI.privatePresets.length ? h('p', { class: 'tiny faint', style: { marginTop: '6px' } }, 'While a private voice is in use, its settings are part of your current setup. Locking the vault switches back to Natural.') : null,
    h('div', { class: 'divider', style: { margin: '14px 0' } }),
    h('h3', { style: { marginBottom: '8px' } }, 'Built-in voices'),
    h('div', { class: 'preset-chips' }, allPresets().filter((p) => p.builtin).map((p) => h('button', { type: 'button', class: 'preset-chip', vars: { '--c': p.color }, title: 'Duplicate to make your own version', onclick: () => {
      S.presets.push({ id: uid(), name: p.name + ' (mine)', desc: p.desc, icon: p.icon, color: p.color, folder: S.presetFolders[0], voice: cloneVoice(p.voice) }); save(); toast('Copied "' + p.name + '" to your presets'); refresh();
    } }, p.icon, ' ', p.name, ' ', h('span', { class: 'faint' }, '+')))));

  return h('div', {}, head('Presets', 'Your own voices, private encrypted voices and the built-in ones.'), presets);
}

function viewProfiles() {
  const profiles = panelX('Audio profiles', 'A profile saves your whole setup: voice, talk mode, volumes, devices and soundboard page.', btn('Save current setup', saveProfile, { icon: 'plus', size: 'sm', kind: 'primary' }),
    S.profiles.length ? h('div', { class: 'list' }, S.profiles.map((pr) => h('div', { class: 'item' },
      h('span', { class: 'ico' }, pr.icon || '🎛️'),
      h('div', { class: 'grow' }, h('div', { class: 'title' }, pr.name), h('div', { class: 'tiny muted' },
        `${presetById(pr.snapshot.activePreset)?.name || 'Custom voice'} · ${{ open: 'open mic', ptt: 'push-to-talk', vad: 'voice activation' }[pr.snapshot.audio.mode]} · page ${S.pages.find((x) => x.id === pr.snapshot.activePage)?.name || '–'}`)),
      btn('Apply', () => act.applyProfile(pr.id), { size: 'sm', kind: 'primary' }),
      btn('', (e) => { const r = e.currentTarget.getBoundingClientRect(); menu(r.left, r.bottom, [
        { label: 'Update with current setup', icon: 'check', onClick: () => { pr.snapshot = act.snapshot(); save(); toast('Profile updated'); refresh(); } },
        { label: 'Rename', icon: 'edit', onClick: async () => { const n = await promptBox('Rename profile', 'Name', pr.name); if (n) { pr.name = n; save(); refresh(); } } },
        { label: 'Change icon', icon: 'sparkles', onClick: async () => { const n = await promptBox('Profile icon', 'Emoji', pr.icon); if (n) { pr.icon = n.slice(0, 4); save(); refresh(); } } },
        '-',
        { label: 'Delete', icon: 'trash', danger: true, onClick: async () => { if (await confirmBox('Delete profile', `Delete "${pr.name}"?`, 'Delete', true)) { S.profiles = S.profiles.filter((x) => x !== pr); save(); refresh(); } } },
      ]); }, { icon: 'edit', size: 'sm', aria: 'More for ' + pr.name }))))
      : h('p', { class: 'muted small' }, 'Set things up the way you like for gaming, streaming or recording, then save it here.'));
  return h('div', {}, head('Profiles', 'A profile saves your whole setup and switches it in one click.'), profiles);
}

// ---------- native engine controls ----------
// Live readout of the measured voice delay while the native engine runs (refreshes itself).
function nativeHeadline() {
  const el = h('p', { class: 'small', role: 'status' });
  const fill = () => {
    const st = native.stats;
    if (!E.nativeRunning || !st?.voicePathMs) { el.textContent = E.nativeRunning ? 'Measuring your voice delay…' : 'Start the mic to measure your voice delay.'; return; }
    const pitch = Math.abs(S.voice.pitch) > 0.01 && S.audio.changerOn ? st.pitchMs || 0 : 0, total = st.voicePathMs + pitch;
    el.textContent = `Your voice in VoxLab: ${total.toFixed(1)} ms (measured: buffers ${st.voicePathMs.toFixed(1)} ms${pitch ? ` + pitch shifter ${pitch.toFixed(1)} ms` : ''}) ${total < 10 ? '· under 10 ms' : '· over 10 ms: try Set up lowest latency'}. Your sound card's converters add about 1-3 ms.`;
  };
  fill();
  const t = setInterval(() => { if (!el.isConnected) return clearInterval(t); fill(); }, 500);
  return el;
}

function nativeControls() {
  const st = S.settings;
  if (!native.available) {
    return desktop ? h('p', { class: 'tiny faint' }, 'Native low-latency engine: available in the Windows app.') : null;
  }
  const opts = (list) => [['default', 'Windows default'], ...list.map((d) => [d.id, d.name + (d.default ? ' (default)' : '')])];
  const dev = (kind) => (kind === 'in' ? native.devices.inputs : native.devices.outputs).find((d) => d.id === S.devices[kind === 'in' ? 'nativeIn' : 'nativeOut']) || (kind === 'in' ? native.devices.inputs : native.devices.outputs).find((d) => d.default);
  const di = dev('in'), dout = dev('out');
  const frames = (d) => (d ? `smallest shared period ${d.sharedMinFrames || '?'} frames (${d.sharedMinFrames ? ((d.sharedMinFrames / d.rate) * 1000).toFixed(2) : '?'} ms), exclusive ${d.exclusiveMinFrames || '?'} frames` : '');
  return h('div', { class: 'stack' },
    h('div', { class: 'eyebrow' }, 'Engine'),
    seg([['web', 'Standard (Web Audio)'], ['native', 'Native low latency (WASAPI)']], st.engine, (v) => act.setEngine(v), 'Audio engine'),
    st.engine !== 'native' ? h('p', { class: 'tiny faint' }, 'The native engine runs your voice outside Chromium with small Windows audio buffers, for the lowest delay your hardware allows.') :
      h('div', { class: 'stack' },
        h('div', { class: 'row', style: { alignItems: 'flex-end' } },
          h('div', { style: { flex: 1, minWidth: '200px' } }, select('Microphone (native)', opts(native.devices.inputs), S.devices.nativeIn, (v) => act.setNativeOption({ devices: { nativeIn: v } }))),
          h('div', { style: { flex: 1, minWidth: '200px' } }, select('Send to (native)', opts(native.devices.outputs), S.devices.nativeOut, (v) => act.setNativeOption({ devices: { nativeOut: v } }))),
          btn('Refresh', async () => { try { await native.listDevices(); refresh(); } catch (err) { toast(err.message, 'error'); } }, { size: 'sm', icon: 'restart' })),
        h('p', { class: 'tiny faint' }, [di ? 'Mic: ' + frames(di) : '', dout ? ' · Output: ' + frames(dout) : ''].join('')),
        nativeHeadline(),
        h('div', { class: 'row' }, btn('Set up lowest latency', () => act.lowestLatency(), { size: 'sm', icon: 'activity' }),
          h('span', { class: 'tiny faint' }, 'Exclusive mode, smallest periods. For under 10 ms with pitch voices your sound card needs about 1-2 ms periods.')),
        h('div', { class: 'eyebrow' }, 'Windows audio mode'),
        seg([['lowlat', 'Low-latency shared (recommended)'], ['exclusive', 'Exclusive (lowest)'], ['shared', 'Standard shared']], st.nativeMode, (v) => act.setNativeOption({ settings: { nativeMode: v } }), 'Windows audio mode'),
        h('p', { class: 'tiny faint' }, st.nativeMode === 'exclusive' ? 'Exclusive mode takes over the microphone and output device: other apps (and VoxLab\'s soundboard on the same device) cannot use them while it runs.'
          : st.nativeMode === 'lowlat' ? 'Uses the smallest period your driver allows in shared mode (often 2.7 ms on Windows 10/11). Other apps keep working. Falls back to standard shared if the driver does not support it.'
            : 'Standard 10 ms Windows periods. Use if the others crackle.'),
        h('div', { class: 'eyebrow' }, 'Period'),
        seg([['0', 'Smallest'], ['128', '128'], ['256', '256'], ['480', '480']], String(st.nativePeriod), (v) => act.setNativeOption({ settings: { nativePeriod: +v } }), 'Native period'),
        h('p', { class: 'tiny faint' }, 'With the native engine: your voice and its effects run natively; the soundboard, test-line previews and voice recording use the standard engine (record the soundboard here, or switch engine to record your voice). Hear myself is not available. Voices that change pitch add about 4-8 ms for the pitch shifter.')),
    h('div', { class: 'divider' }));
}

// ---------- SETTINGS ----------
function cableDevice() { return UI.devices.outputs.find(([, n]) => /cable|vb-audio|voicemeeter|blackhole|loopback|virtual/i.test(n)); }

async function runChecks(out) {
  out.replaceChildren(h('p', { class: 'muted small' }, 'Checking your audio…'));
  const res = [];
  const add = (st, title, fix) => res.push({ st, title, fix });
  await refreshDevices();
  let perm = 'unknown';
  try { perm = (await navigator.permissions.query({ name: 'microphone' })).state; } catch {}
  if (perm === 'denied') add('bad', 'Microphone access is blocked', 'Open Windows Settings > Privacy & security > Microphone, turn on microphone access for desktop apps, then restart VoxLab.');
  if (!UI.devices.inputs.length) add('bad', 'No microphone found', 'Plug in a microphone or headset. If it is plugged in, check that it is enabled in Windows Sound settings > Input.');
  else add('ok', `${UI.devices.inputs.length} microphone${UI.devices.inputs.length === 1 ? '' : 's'} found`, '');
  if (S.devices.input !== 'default' && !UI.devices.inputs.some((d) => d[0] === S.devices.input)) add('warn', 'Your chosen microphone is not connected', 'Pick another microphone above, or reconnect it.');
  if (!E.micOn) { try { await E.startMic(); } catch (err) { add('bad', 'The microphone could not start', err.message); } }
  if (E.micOn) {
    let peak = -120;
    const t0 = performance.now();
    out.replaceChildren(h('p', {}, h('b', {}, 'Say something now…'), ' listening for 3 seconds.'));
    while (performance.now() - t0 < 3000) { const l = E.levels(); peak = Math.max(peak, l.in.peak); await new Promise((r) => setTimeout(r, 50)); }
    if (peak < -55) add('bad', 'No sound from the microphone', 'Check that the mic is not muted (hardware switch or Windows), pick the right microphone above, or raise Input volume on the Voice Changer page.');
    else if (peak < -30) add('warn', `Microphone is quiet (peak ${Math.round(peak)} dB)`, 'Move closer, raise Input volume on the Voice Changer page, or raise the mic level in Windows Sound settings.');
    else if (peak > -1) add('warn', 'Microphone is clipping (too loud)', 'Lower Input volume or move further from the mic.');
    else add('ok', `Microphone level is good (peak ${Math.round(peak)} dB)`, '');
  }
  if (!UI.devices.outputs.length) add('bad', 'No output devices found', 'Connect speakers or headphones.');
  const lat = E.latencyMs();
  if (lat > 120) add('warn', `High delay (about ${lat} ms)`, 'Set the audio buffer to Auto or 128 in Settings > Audio engine. Bluetooth headphones add extra delay; wired is faster.');
  else add('ok', `Delay is about ${lat} ms`, '');
  const cable = cableDevice();
  if (!cable) add('warn', 'No virtual audio cable found', 'To use your changed voice in Discord or games, install a free virtual cable (see the setup guide above). Without one, only you hear the voice.');
  else if (S.devices.output !== cable[0]) add('warn', `Virtual cable "${cable[1]}" is installed but not selected`, 'Set "Send to" above to the cable, then pick the cable\'s output (for example "CABLE Output") as the microphone in Discord.');
  else add('ok', `Sending to "${cable[1]}"`, 'In Discord or your game, pick the cable\'s output as your microphone.');
  if (cable && S.devices.output === cable[0] && S.devices.monitor === cable[0]) add('warn', 'Headphones are set to the virtual cable', 'Set Headphones to your real headphones so you can hear sounds and previews.');
  if (S.audio.muted) add('warn', 'Your microphone is muted in VoxLab', 'Press the mic button in the top bar to unmute.');
  if (S.audio.mode === 'ptt') add('ok', 'Push-to-talk is on', `Hold ${showKey(S.hotkeys.ptt) || '(no key set)'} to talk.`);
  out.replaceChildren(...res.map((r) => h('div', { class: 'check' }, h('span', { class: 'st ' + r.st, 'aria-label': { ok: 'OK', warn: 'Warning', bad: 'Problem' }[r.st] }, r.st === 'ok' ? '✓' : '!'),
    h('div', {}, h('b', {}, r.title), r.fix ? h('p', { class: 'small muted' }, r.fix) : null))));
}

const HELP = [
  ['Microphone not detected', ['Check the cable or USB connection and try another port.', 'Windows Settings > Privacy & security > Microphone: allow desktop apps.', 'Windows Settings > System > Sound > Input: make sure the mic is enabled.', 'Press Start mic again, or pick it in the Microphone list.']],
  ['No output sound', ['Check "Send to" and "Headphones" above and press the Test buttons.', 'If Send to is a virtual cable, you will only hear yourself with Hear myself on and Headphones set to your real headphones.', 'Check the Windows volume mixer: VoxLab should not be muted.']],
  ['Wrong input or output device', ['Pick the right device in the lists above. VoxLab remembers it.', 'If a device was unplugged, VoxLab switches to the default and shows a notice.']],
  ['Microphone too quiet', ['Raise Input volume on the Voice Changer page.', 'Raise the mic level in Windows Sound settings > Input > Properties.', 'Turn on Auto gain below.']],
  ['Too much delay', ['Set the audio buffer to Auto or 128 (Settings > Audio engine).', 'Set the pitch shifter to Fast.', 'Use wired headphones; Bluetooth adds 100–200 ms.', 'Use Measure round trip to see the real delay.']],
  ['Crackling or dropouts', ['Set Audio buffer to Balanced or Most stable.', 'Close heavy apps, or set Windows power mode to Best performance.']],
  ['Clipping (distorted, red CLIP light)', ['Lower Input volume, or move back from the mic.', 'Lower Output volume or soundboard volume.', 'Turn up Compression in Voice Studio.']],
  ['Discord or a game does not hear the voice', ['Install a virtual cable (guide above).', 'In VoxLab set Send to: CABLE Input.', 'In Discord: Settings > Voice & Video > Input device: CABLE Output. Turn off Discord noise suppression (Krisp) if it cuts the effect.', 'Make sure VoxLab\'s microphone is on and not muted.']],
];

function viewSettings(section) {
  const st = S.settings;
  const cable = cableDevice();
  const checksOut = h('div', { class: 'stack' });
  const devices = panel('Audio devices', 'Choose your microphone, where the changed voice is sent, and what you hear.',
    h('div', { class: 'stack' },
      deviceSelect('input', 'Microphone'),
      h('div', { class: 'row', style: { alignItems: 'flex-end' } }, h('div', { style: { flex: 1 } }, deviceSelect('output', 'Send to (Discord, games and OBS listen here)')), btn('Test', () => E.testTone('routed'), { size: 'sm', icon: 'play' })),
      h('div', { class: 'row', style: { alignItems: 'flex-end' } }, h('div', { style: { flex: 1 } }, deviceSelect('monitor', 'Headphones (what you hear: previews, sounds, Hear myself)')), btn('Test', () => E.testTone('monitor'), { size: 'sm', icon: 'play' })),
      UI.devices.inputs.length && !UI.devices.inputs[0][1].startsWith('Microphone ') ? null : h('p', { class: 'tiny faint' }, 'Device names appear after you start the microphone once.'),
      h('div', { class: 'divider' }),
      h('div', { class: 'row' },
        toggle('Noise suppression', S.audio.browserNS, (v) => act.setAudio({ browserNS: v }), 'Removes steady background noise before effects'),
        toggle('Echo cancellation', S.audio.echoCancel, (v) => act.setAudio({ echoCancel: v }), 'Useful if you use speakers instead of headphones'),
        toggle('Auto gain', S.audio.autoGain, (v) => act.setAudio({ autoGain: v }), 'Automatically evens out mic volume')),
      toggle('Start the microphone when VoxLab opens', st.micOnLaunch, (v) => { st.micOnLaunch = v; save(); })));

  const routing = h('section', { class: 'panel', id: 'sec-routing' },
    h('div', { class: 'panel-head' }, h('div', {}, h('h2', {}, 'Use your voice in Discord, games and OBS'), h('p', {}, 'How audio routing works')), h('span', { class: 'spacer' }),
      cable ? h('span', { class: 'chip on' }, '✓ Found: ' + cable[1]) : h('span', { class: 'chip' }, 'No virtual cable found')),
    h('p', { class: 'small muted' }, 'Windows does not let normal apps create a new microphone. VoxLab works with a free "virtual audio cable": VoxLab plays your changed voice into the cable, and Discord listens to the other end of the cable like a microphone.'),
    h('ol', { class: 'steps' },
      h('li', {}, 'Install VB-CABLE (free) from ', helpLink('https://vb-audio.com/Cable/', 'vb-audio.com/Cable'), ', then restart your computer. This is a separate driver with its own terms.'),
      h('li', {}, 'In VoxLab, set ', h('b', {}, 'Send to'), ' to "CABLE Input" and ', h('b', {}, 'Headphones'), ' to your real headphones.'),
      h('li', {}, 'In Discord: Settings > Voice & Video > Input device: "CABLE Output". Turn off Discord noise suppression if it removes the effect.'),
      h('li', {}, 'In OBS: add an Audio Input Capture with "CABLE Output". In games: pick "CABLE Output" as the voice chat microphone.'),
      h('li', {}, 'Soundboard sounds go to the cable too, so your friends hear them. Turn on "Hear in headphones" on the Soundboard page to hear them yourself.')),
    cable && S.devices.output !== cable[0] ? btn('Use "' + cable[1] + '" as Send to', () => setDevice('output', cable[0]), { kind: 'primary', icon: 'link' }) : null,
    h('p', { class: 'tiny faint', style: { marginTop: '8px' } }, 'On a Mac, the free BlackHole driver (', helpLink('https://existential.audio/blackhole/', 'existential.audio'), ') does the same job.'));

  const trouble = h('section', { class: 'panel', id: 'sec-troubleshoot' },
    h('div', { class: 'panel-head' }, h('div', {}, h('h2', {}, 'Audio troubleshooter'), h('p', {}, 'Checks your mic, devices, delay and routing, and tells you how to fix problems.')), h('span', { class: 'spacer' }),
      btn('Run audio check', () => runChecks(checksOut), { kind: 'primary', icon: 'wrench' })),
    checksOut, h('div', { style: { height: '10px' } }),
    h('div', { class: 'stack' }, HELP.map(([title, steps]) => h('details', { class: 'help' }, h('summary', {}, title), h('ol', {}, steps.map((s) => h('li', {}, s)))))));

  const keyRows = HOTKEY_ACTIONS.map(([id, label]) => h('div', { class: 'item' }, h('div', { class: 'grow' }, label),
    S.hotkeys[id] && desktop && st.globalHotkeys ? h('span', { class: 'tiny faint' }, globalSafe(S.hotkeys[id]) ? (UI.globalFailed.includes(S.hotkeys[id]) ? 'taken by another app' : 'works everywhere') : 'only in VoxLab') : null,
    hotkeyButton(S.hotkeys[id], 'act:' + id, (k) => { S.hotkeys[id] = k; save(); refresh(); })));
  const others = bindings().filter((b) => !b.key.startsWith('act:'));
  const hotkeys = panel('Hotkeys', desktop ? 'Hotkeys with Ctrl, Alt, an F-key or a numpad key also work while you are in a game or another app.' : 'Hotkeys work while VoxLab is focused.',
    desktop ? toggle('Hotkeys work in other apps (global)', st.globalHotkeys, (v) => { st.globalHotkeys = v; save(); registerHotkeys(); refresh(); }) : null,
    h('div', { class: 'list', style: { marginTop: '10px' } }, keyRows),
    others.length ? h('div', { class: 'stack', style: { marginTop: '14px' } }, h('h3', {}, 'Sounds, sequences and voices'),
      h('div', { class: 'list' }, others.map((b) => h('div', { class: 'item' }, h('div', { class: 'grow' }, b.label), h('span', { class: 'kbd' }, showKey(b.acc)),
        btn('', () => { clearBinding(b.key); registerHotkeys(); refresh(); }, { icon: 'x', size: 'sm', kind: 'ghost', aria: 'Clear hotkey for ' + b.label }))))) : null,
    h('p', { class: 'tiny faint', style: { marginTop: '10px' } }, 'Set sound hotkeys by right-clicking a sound > Edit.'));

  const appearance = panel('Appearance', null, h('div', { class: 'stack' },
    h('div', { class: 'row' }, h('span', { class: 'small muted', style: { width: '110px' } }, 'Theme'), seg([['dark', 'Dark'], ['light', 'Light'], ['system', 'Match Windows']], st.theme, (v) => { st.theme = v; save(); applyAppearance(); }, 'Theme')),
    h('div', { class: 'row' }, h('span', { class: 'small muted', style: { width: '110px' } }, 'Accent color'),
      h('div', { class: 'swatches' }, ACCENTS.map((c) => h('button', { type: 'button', class: 'swatch', vars: { '--c': c }, 'aria-label': 'Accent ' + c, 'aria-pressed': String(st.accent === c), onclick: () => { st.accent = c; save(); applyAppearance(); refresh(); } })),
        h('input', { type: 'color', value: st.accent, 'aria-label': 'Custom accent color', onchange: (e) => { st.accent = e.target.value; save(); applyAppearance(); refresh(); } }))),
    h('div', { class: 'row' }, h('span', { class: 'small muted', style: { width: '110px' } }, 'Buttons'), seg([['rounded', 'Rounded'], ['square', 'Square'], ['pill', 'Pill']], st.buttons, (v) => { st.buttons = v; save(); applyAppearance(); }, 'Button style')),
    slider({ label: 'Interface size', value: st.scale, min: 0.8, max: 1.4, step: 0.05, fmt: pctf, onInput: (v) => { st.scale = v; save(); applyAppearance(); } }),
    h('div', { class: 'row' }, toggle('High contrast', st.contrast, (v) => { st.contrast = v; save(); applyAppearance(); }), toggle('Animations', st.motion, (v) => { st.motion = v; save(); applyAppearance(); }))));

  const experience = panel('Experience', null, h('div', { class: 'stack' },
    h('div', { class: 'row' }, h('span', { class: 'small muted', style: { width: '110px' } }, 'Mode'), seg([['beginner', 'Simple'], ['advanced', 'Advanced']], st.mode, (v) => { st.mode = v; save(); refresh(); }, 'Experience mode')),
    h('p', { class: 'tiny faint' }, 'Advanced adds the 5-band equalizer, echo repeats and robot tone in Voice Studio.'),
    select('New sounds, when already playing', [['overlap', 'Overlap (play again on top)'], ['restart', 'Restart'], ['stopOthers', 'Stop all other sounds']], st.newSoundMode, (v) => { st.newSoundMode = v; save(); }),
    h('div', { class: 'row' }, btn('Show the welcome tour again', startOnboarding, { size: 'sm' }), btn('Customize dashboard', () => { UI.dashEdit = true; go('home'); }, { size: 'sm' }))));

  const pn = st.panel;
  const quick = panel('Quick access panel', 'The small always-on-top window for gaming. Open it with the button in the top bar or ' + (showKey(S.hotkeys.compact) || 'its hotkey') + '.', h('div', { class: 'stack' },
    select('Buttons to show', [['favorites', 'Favorite sounds'], ['page', 'Sounds from one page']], pn.pads, (v) => { pn.pads = v; save(); refresh(); }),
    pn.pads === 'page' ? select('Page', S.pages.map((p) => [p.id, p.name]), pn.page, (v) => { pn.page = v; save(); }) : null,
    slider({ label: 'Number of buttons', value: pn.count, min: 4, max: 24, step: 1, fmt: (v) => v, onInput: (v) => { pn.count = v; save(); } }),
    h('div', { class: 'row' },
      toggle('Voice picker', pn.showPreset, (v) => { pn.showPreset = v; save(); }),
      toggle('Master volume', pn.showMaster, (v) => { pn.showMaster = v; save(); })),
    toggle('Don\'t take focus from games when clicked', pn.noFocus, (v) => { pn.noFocus = v; save(); }, 'Clicking the panel will not pull focus away from the game you are playing. Keyboard input in the panel is then off.'),
    slider({ label: 'Panel opacity', value: pn.opacity, min: 0.4, max: 1, step: 0.05, fmt: pctf, onInput: (v) => { pn.opacity = v; save(); } }),
    btn('Open quick access panel', () => act.compact(true), { icon: 'minimize', size: 'sm' })));

  const data = panel('Your data & privacy', 'Backups, encryption, data location and deleting data now live in Privacy & Security.', h('div', { class: 'row' },
    btn('Open Privacy & Security', () => go('privacy'), { icon: 'shield', kind: 'primary' }),
    btn('Export all my data', () => exportBackup({ sounds: true, recordings: true }), { icon: 'download' }),
    btn('Restore a backup', importBackup, { icon: 'upload' })));

  const about = panel('About', null, h('dl', { class: 'kv' },
    h('dt', {}, 'App'), h('dd', {}, 'VoxLab ' + (UI.info?.version || '2.0.0')),
    UI.info ? [h('dt', {}, 'Engine'), h('dd', {}, `Electron ${UI.info.versions.electron} · Chromium ${UI.info.versions.chrome}`)] : null,
    h('dt', {}, 'Works offline'), h('dd', {}, 'Yes, everything. No account, no email, no tracking.'),
    h('dt', {}, 'Audio'), h('dd', {}, E.ctx ? `${E.ctx.sampleRate} Hz, buffer ${st.buffer === 'custom' ? st.latencyMs + ' ms' : st.buffer}` : '–'),
    h('dt', {}, 'Global hotkeys'), h('dd', {}, desktop ? (st.globalHotkeys ? 'On' : 'Off') : 'Desktop app only')));


  // ---------- audio engine & latency monitor ----------
  const bufOpts = [['auto', 'Auto'], [64, '64'], [128, '128'], [256, '256'], [512, '512'], ['custom', 'Custom ms']];
  const engine = h('section', { class: 'panel', id: 'sec-engine' },
    h('div', { class: 'panel-head' }, h('div', {}, h('h2', {}, 'Audio engine'), h('p', {}, 'Buffer size trades delay for stability. The audio system may round your choice up; the real value is shown below.'))),
    h('div', { class: 'stack' },
      nativeControls(),
      h('div', { class: 'eyebrow' }, st.engine === 'native' && native.available ? 'Standard engine buffer (soundboard, previews)' : 'Buffer (frames)'),
      seg(bufOpts.map(([v, t]) => [String(v), t]), String(st.buffer), (v) => act.setBuffer(/^\d+$/.test(v) ? +v : v), 'Audio buffer'),
      st.buffer === 'custom' ? h('div', { class: 'row', style: { alignItems: 'flex-end' } }, h('div', { style: { flex: 1 } }, slider({ label: 'Buffer size', value: st.latencyMs, min: 1, max: 200, step: 1, fmt: (v) => v + ' ms', onInput: (v) => { st.latencyMs = v; save(); } })),
        btn('Apply', () => act.setBuffer('custom'), { size: 'sm' })) : null,
      h('p', { class: 'tiny faint' }, 'Auto is recommended: Chromium picks the smallest size your device runs reliably. Choose a larger buffer if you hear crackles.'),
      h('div', { class: 'divider' }),
      h('div', { class: 'eyebrow' }, 'Pitch shifter'),
      seg([['fast', 'Fast (about 5 ms)'], ['balanced', 'Balanced (about 6 ms)'], ['smooth', 'Smooth (about 7 ms)']], S.audio.pitchWindow, (v) => act.setAudio({ pitchWindow: v }), 'Pitch shifter quality'),
      h('p', { class: 'tiny faint' }, 'Only used when a voice changes pitch. Fast adds the least delay; Smooth sounds cleaner on big pitch shifts.'),
      h('div', { class: 'divider' }),
      slider({ label: 'Master volume (everything you send)', value: S.audio.master, min: 0, max: 1.5, step: 0.01, fmt: pctf, onInput: (v) => act.setAudio({ master: v }) }),
      h('div', { class: 'row' },
        toggle('Output limiter', S.audio.limiter, (v) => act.setAudio({ limiter: v }, true), 'Catches peaks so loud voices or stacked sounds never hard-clip. Recommended.'),
        toggle('Hear everything I send', S.audio.monitorAll, (v) => act.setAudio({ monitorAll: v }), 'Plays the final mix (voice + soundboard) in your headphones, exactly as Discord hears it. Needs Headphones set to a different device than Send to.')),
      S.audio.limiter ? h('div', { class: 'cols' },
        slider({ label: 'Limiter ceiling', value: S.audio.limitDb, min: -12, max: -0.5, step: 0.5, fmt: (v) => v + ' dB', onInput: (v) => act.setAudio({ limitDb: v }) }),
        slider({ label: 'Limiter release', value: S.audio.limitRelease, min: 0.02, max: 0.5, step: 0.01, fmt: (v) => Math.round(v * 1000) + ' ms', onInput: (v) => act.setAudio({ limitRelease: v }) })) : null,
      h('div', { class: 'divider' }),
      h('div', { class: 'eyebrow' }, 'Soundboard limits'),
      h('div', { class: 'cols' },
        slider({ label: 'Sounds at once (total)', value: S.audio.maxVoices, min: 4, max: 64, step: 1, fmt: (v) => v, onInput: (v) => act.setAudio({ maxVoices: v }), tip: 'When full, the oldest lower-priority sound stops first' }),
        slider({ label: 'Copies of one sound', value: S.audio.maxPerSound, min: 1, max: 16, step: 1, fmt: (v) => v, onInput: (v) => act.setAudio({ maxPerSound: v }), tip: 'Stops runaway playback when a button is pressed rapidly' }))));

  const latRows = h('dl', { class: 'kv lat' });
  const fillLat = () => {
    const li = E.latencyInfo();
    if (!li) return latRows.replaceChildren(h('dt', {}, 'Engine'), h('dd', {}, 'Starting…'));
    const ms = (v) => (v == null ? 'not reported' : v.toFixed(1) + ' ms');
    const row = (k, v, tip) => [h('dt', { title: tip || null }, k), h('dd', {}, v)];
    if (E.nativeRunning && native.info) {
      const i = native.info, st = native.stats || {}, m = native.measured;
      const per = (x) => `${x.periodFrames} frames (${x.periodMs.toFixed(2)} ms), ${x.mode}, ${x.bits}-bit ${x.float ? 'float' : 'PCM'}, ${x.channels} ch`;
      const pitchMs = Math.abs(S.voice.pitch) > 0.01 && S.audio.changerOn ? st.pitchMs || 0 : 0;
      const outQ = st.outputQueueMs ?? (i.output.mode === 'exclusive' ? (i.output.bufferFrames / i.output.rate) * 1000 : 2 * i.output.periodMs);
      return latRows.replaceChildren(
        ...row('Engine', 'Native (WASAPI) · ' + (i.rate / 1000).toFixed(1) + ' kHz'),
        ...row('Microphone', i.input.name), ...row('Mic period', per(i.input), 'Reported by Windows for this stream'),
        ...row('Send to', i.output.name), ...row('Output period', per(i.output) + ` · buffer ${i.output.bufferFrames} frames`, 'Reported by Windows for this stream'),
        ...row('Windows stream latency', `in ${ms(i.input.streamLatencyMs)}, out ${ms(i.output.streamLatencyMs)}`, 'IAudioClient::GetStreamLatency'),
        ...row('Input safety buffer', st.bufferMs != null ? ms(st.bufferMs) : 'starting', 'Grows by itself only if the microphone and output clocks drift apart'),
        ...row('Output queue', ms(outQ), 'Audio waiting in the output buffer. Exclusive: one period. Shared: one period + 1 ms, growing by itself only if the output runs dry'),
        ...row('Pitch shifter', pitchMs ? ms(pitchMs) + ' (average, reported by the shifter)' : 'not in use', 'Follows your voice: about half of its pitch period'),
        ...row('Voice path (measured)', st.voicePathMs ? ms(st.voicePathMs) + ' + pitch shifter ' + ms(pitchMs) + ' = ' + ms(st.voicePathMs + pitchMs) : 'starting', 'Timed with the PC clock: from the moment the sample was recorded (at the latest, just before Windows handed it to VoxLab) until the output device plays it. Conservative; excludes only the converters in your sound card.'),
        ...row('Voice path (device clocks)', st.deviceVoicePathMs ? ms(st.deviceVoicePathMs) + ' (as reported by the drivers)' : 'not reported', 'The same path timed with the drivers\' own capture and playback clocks. Some drivers, virtual ones especially, report these loosely.'),
        ...row('Measured round trip', m ? `${m.ms.toFixed(1)} ms (median of ${m.runs}, ${m.min.toFixed(1)}–${m.max.toFixed(1)})` : 'not measured yet', 'A click handed to the output buffer, timed until it is read back from the microphone buffer: every buffer your voice waits in, plus the path between the devices'),
        ...row('Path between devices', m?.deviceMs != null ? ms(m.deviceMs) + ' (as reported by the drivers)' : 'not measured yet', 'Part of the round trip outside VoxLab, timed with the audio device clocks: converters and air (speaker to mic), or a virtual cable. Some drivers, especially virtual ones, report these clocks loosely.'),
        ...row('Inside VoxLab (estimate)', ms(i.input.periodMs + (st.bufferMs || 0) + outQ + pitchMs), 'Mic period + input safety buffer + output queue + pitch shifter, from the sizes Windows reported'),
        ...row('Your voice delay', m ? `about ${(m.ms + (st.bufferMs || 0) + pitchMs).toFixed(1)} ms` : 'measure first', 'Measured round trip + input safety buffer + pitch shifter. Slightly high: it includes the speaker-to-mic path (about 0.3 ms per 10 cm), which your voice does not take.'),
        ...row('Dropouts', `${st.underruns ?? 0} input underruns, ${st.outputStarved ?? 0} output starved, ${st.inputGlitches ?? 0} reported by Windows`),
        ...row('Audio thread load', st.loadAvg != null ? `${st.loadAvg.toFixed(1)}% avg, ${st.loadMax.toFixed(1)}% peak` : 'starting'),
        ...row('Sounds playing', String(li.voices) + ' (standard engine)'));
    }
    latRows.replaceChildren(
      ...row('Status', li.state === 'running' ? 'Running' : li.state),
      ...row('Microphone', li.inputDevice || (E.micOn ? deviceName('input') : 'Off')),
      ...row('Send to', deviceName('output')),
      ...row('Sample rate', (li.sampleRate / 1000).toFixed(1) + ' kHz'),
      ...row('Processing buffer', `${li.bufferFrames} frames (${ms(li.baseMs)})`, 'AudioContext.baseLatency, reported by Chromium'),
      ...row('Output latency', ms(li.outputMs), 'AudioContext.outputLatency, reported by the audio system'),
      ...row('Input latency', ms(li.inputMs), 'Reported by the microphone track when available'),
      ...row('Pitch shifter', li.pitchMs ? ms(li.pitchMs) + ' (average, reported by the shifter)' : 'not in use', 'Follows your voice: about crossfade + half a pitch period'),
      ...row('Estimated one-way', ms(li.baseMs + li.outputMs + (li.inputMs || 0) + li.pitchMs), 'Sum of the values above. An estimate, not a measurement.'),
      ...row('Measured round trip', li.measured ? `${li.measured.ms.toFixed(1)} ms (median of ${li.measured.runs}, ${li.measured.min.toFixed(1)}–${li.measured.max.toFixed(1)})` : 'not measured yet'),
      ...row('Dropouts (underruns)', li.playout ? `${li.playout.underrunEvents} (${li.playout.underrunMs.toFixed(0)} ms of ${(li.playout.totalMs / 1000).toFixed(0)} s)` : li.render ? `${(li.render.underrunRatio * 100).toFixed(2)}% of blocks` : 'not reported by this Chromium', 'AudioContext.playoutStats or renderCapacity'),
      ...row('Audio thread load', li.render ? `${(li.render.averageLoad * 100).toFixed(1)}% avg, ${(li.render.peakLoad * 100).toFixed(1)}% peak` : 'not reported by this Chromium'),
      ...row('Active effects', li.effects.length ? li.effects.map((k) => MODULE_NAMES[k]).join(', ') : 'none (no effect processing running)'),
      ...row('Sounds playing', String(li.voices)),
      ...row('Sound trigger time', li.trigger.warmAvg != null ? `${li.trigger.warmAvg.toFixed(1)} ms avg, ${li.trigger.warmMax.toFixed(1)} ms max (decoded sounds)` : 'play a sound to measure', 'From your key or click to the sound being scheduled, measured in the app'));
  };
  fillLat();
  const latTimer = setInterval(() => { if (!latRows.isConnected) return clearInterval(latTimer); fillLat(); }, 1000);
  const measureOut = h('p', { class: 'small', role: 'status' });
  const monitor = h('section', { class: 'panel', id: 'sec-latency' },
    h('div', { class: 'panel-head' }, h('div', {}, h('h2', {}, 'Latency monitor'), h('p', {}, 'Live values from the audio system. Estimates are labelled; only the round trip is measured.'))),
    latRows,
    h('div', { class: 'divider' }),
    h('div', { class: 'row' }, btn('Measure round trip', async () => {
      measureOut.textContent = 'Measuring: VoxLab plays 5 short clicks to your headphones/speakers and listens with the microphone…';
      try { const m = E.nativeRunning ? await native.measure(5) : await E.measureRoundTrip(5); measureOut.textContent = `Measured round trip: ${m.ms.toFixed(1)} ms (median of ${m.runs}).`; }
      catch (err) { measureOut.textContent = err.message; }
      fillLat();
    }, { icon: 'activity' }), h('span', { class: 'tiny faint' }, 'Needs the mic on. Hold it near the speaker or use a loopback cable. Wireless headsets add 100+ ms.')),
    measureOut);
  const view = h('div', {}, head('Settings', 'Devices, audio engine, hotkeys and appearance.'),
    h('div', { class: 'cols-2' }, h('div', { class: 'stack' }, devices, engine, monitor, routing, trouble), h('div', { class: 'stack' }, hotkeys, quick, appearance, experience, data, about)));
  if (section) requestAnimationFrame(() => document.getElementById('sec-' + section)?.scrollIntoView({ behavior: 'smooth', block: 'start' }));
  return view;
}

// ---------- BACKUP & RESTORE ----------
// Backups are files you save yourself. They can be sealed with a password (AES-256-GCM, Argon2id).
// Protected recordings and private presets stay encrypted inside a backup either way.
export async function exportBackup({ sounds = true, recordings: withRecs = false } = {}) {
  let pw = null, encrypt = true;
  const pwIn = h('input', { type: 'password', autocomplete: 'off', 'aria-label': 'Backup password' });
  const pwIn2 = h('input', { type: 'password', autocomplete: 'off', 'aria-label': 'Repeat backup password' });
  const fields = h('div', { class: 'stack' }, field('Password', pwIn), field('Repeat password', pwIn2));
  const err = h('p', { class: 'small', style: { color: 'var(--danger)' }, role: 'alert' });
  const go2 = await new Promise((resolve) => {
    let ok = false;
    modal('Export backup', h('div', { class: 'stack' },
      h('p', { class: 'small muted' }, `Includes settings, presets, soundboards and profiles${sounds ? ', imported sounds' : ''}${withRecs ? ' and recordings' : ''}. The file is saved where you choose and never uploaded.`),
      toggle('Encrypt this backup with a password', true, (v) => { encrypt = v; fields.classList.toggle('hidden', !v); }),
      fields, err,
      h('p', { class: 'tiny faint' }, 'Encrypted backups use AES-256-GCM with an Argon2id password key. If you forget the password, the backup cannot be opened.')),
    [{ label: 'Cancel', kind: 'ghost' }, { label: 'Export', kind: 'primary', icon: 'download', onClick: () => {
      if (encrypt) {
        if (pwIn.value.length < 8) { err.textContent = 'Use at least 8 characters.'; return false; }
        if (pwIn.value !== pwIn2.value) { err.textContent = 'The two passwords are different.'; return false; }
        pw = pwIn.value;
      }
      ok = true;
    } }], { onClose: () => { pwIn.value = ''; pwIn2.value = ''; resolve(ok); } });
  });
  if (!go2) return;
  const wait = modal('Preparing backup…', h('p', { class: 'muted' }, 'Collecting your data' + (pw ? ' and encrypting it' : '') + '.'));
  try {
    const out = { type: 'voxlab-backup', version: 2, created: new Date().toISOString(), state: { ...S, view: 'home' }, blobs: {}, recordings: null };
    if (sounds) {
      for (const s of Object.values(S.sounds)) {
        if (s.source.type !== 'file' || out.blobs[s.source.blobId]) continue;
        const b = await blobs.get(s.source.blobId);
        if (b) out.blobs[s.source.blobId] = await blobToDataURL(b);
      }
    }
    if (withRecs) {
      out.recordings = [];
      for (const r of await recordings.all()) {
        if (r.protected) out.recordings.push({ ...r, data: await blobToDataURL(r.data) });
        else out.recordings.push({ ...r, blob: await blobToDataURL(r.blob) });
      }
    }
    let bytes = new TextEncoder().encode(JSON.stringify(out));
    let name = 'voxlab-backup-' + new Date().toISOString().slice(0, 10);
    if (pw) { bytes = new TextEncoder().encode(JSON.stringify(await sealWithPassword(pw, bytes, 'voxlab-backup'))); name += '-encrypted'; }
    pw = null;
    download(new Blob([bytes], { type: 'application/json' }), name + '.voxlab');
    toast('Backup exported' + (out.recordings ? ' with recordings' : ''));
  } catch (err2) { toast('Backup failed: ' + err2.message, 'error'); }
  finally { wait.close(); }
}

export async function importBackup() {
  const [f] = await pickFiles('.voxlab,.json,application/json', false);
  if (!f) return;
  let data;
  try {
    data = JSON.parse(await f.text());
    if (data.type === 'voxlab-encrypted') {
      const pw = await askPassword('Open encrypted backup', { text: 'Enter the password you chose when exporting this backup.', okLabel: 'Open' });
      if (!pw) return;
      data = JSON.parse(new TextDecoder().decode(await openWithPassword(pw, data)));
    }
    if (data.type !== 'voxlab-backup' || !data.state) throw new Error('not a VoxLab backup');
  } catch (err) { toast('Could not open the backup: ' + err.message, 'error'); return; }
  let mode = 'merge';
  const nRecs = (data.recordings || []).length;
  modal('Restore backup', h('div', { class: 'stack' },
    h('p', {}, `Backup from ${new Date(data.created).toLocaleString()}: ${Object.keys(data.state.sounds || {}).length} sounds, ${(data.state.presets || []).length} presets, ${(data.state.profiles || []).length} profiles${nRecs ? `, ${nRecs} recordings` : ''}.`),
    seg([['merge', 'Merge: keep mine, add what is new'], ['replace', 'Replace everything with the backup']], mode, (v) => (mode = v), 'Restore mode'),
    h('p', { class: 'small muted' }, 'Merge keeps your current items. If an item exists in both with different content, the backup copy is added next to yours. Replace also replaces your recordings if the backup contains any.')),
  [{ label: 'Cancel', kind: 'ghost' }, { label: 'Restore', kind: 'primary', onClick: async () => {
    try {
      for (const [id, url] of Object.entries(data.blobs || {})) { if (mode === 'replace' || !(await blobs.get(id))) await blobs.put(id, await dataURLToBlob(url)); }
      const b = data.state;
      const sameVault = !b.vault || !S.vault || S.vault.kdf.salt === b.vault.kdf.salt;
      const recs = [];
      let skipped = 0;
      for (const r of data.recordings || []) {
        if (r.protected && mode === 'merge' && !sameVault) { skipped++; continue; }
        recs.push(r.protected ? { ...r, data: await dataURLToBlob(r.data) } : { ...r, blob: await dataURLToBlob(r.blob) });
      }
      if (mode === 'replace') {
        if (data.recordings) { await recordings.clear(); if (recs.length) await recordings.putMany(recs); }
        saveState({ ...b, view: 'home' }, true); location.reload(); return;
      }
      const existing = new Set((await recordings.all()).map((r) => r.id));
      const fresh = recs.filter((r) => !existing.has(r.id));
      if (fresh.length) await recordings.putMany(fresh);
      if (b.vault && !S.vault) { S.vault = b.vault; S.vaultPresets = b.vaultPresets || []; }
      else if (b.vault && sameVault) { for (const vp of b.vaultPresets || []) if (!S.vaultPresets.some((x) => x.id === vp.id)) S.vaultPresets.push(vp); }
      else if (b.vault) skipped += (b.vaultPresets || []).length;
      for (const p of b.presets || []) { const mine = S.presets.find((x) => x.id === p.id); if (!mine) S.presets.push(p); else if (JSON.stringify(mine) !== JSON.stringify(p)) S.presets.push({ ...p, id: uid(), name: p.name + ' (backup)' }); }
      for (const [id, s] of Object.entries(b.sounds || {})) if (!S.sounds[id]) S.sounds[id] = { ...s, hotkey: findConflict(s.hotkey) ? '' : s.hotkey };
      for (const p of b.pages || []) { const mine = S.pages.find((x) => x.id === p.id); if (!mine) S.pages.push(p); else for (const id of p.sounds) if (!mine.sounds.includes(id) && S.sounds[id]) mine.sounds.push(id); }
      for (const q of b.sequences || []) if (!S.sequences.some((x) => x.id === q.id)) S.sequences.push({ ...q, hotkey: findConflict(q.hotkey) ? '' : q.hotkey });
      for (const p of b.profiles || []) if (!S.profiles.some((x) => x.id === p.id)) S.profiles.push(p);
      for (const c of b.categories || []) if (!S.categories.includes(c)) S.categories.push(c);
      for (const c of b.presetFolders || []) if (!S.presetFolders.includes(c)) S.presetFolders.push(c);
      for (const c of b.recFolders || []) if (!S.recFolders.includes(c)) S.recFolders.push(c);
      saveState(S, true); registerHotkeys(); dropRecCache();
      if (vault.unlocked) await loadPrivatePresets();
      toast('Backup merged' + (fresh.length ? `, ${fresh.length} recording${fresh.length === 1 ? '' : 's'} added` : '') + (skipped ? `. ${skipped} protected item${skipped === 1 ? '' : 's'} skipped: they use a different vault password.` : ''));
      refresh();
    } catch (err) { toast('Restore failed: ' + err.message, 'error'); }
  } }]);
}

// ---------- QUICK ACCESS (compact) ----------
export function renderCompact(el) {
  const pn = S.settings.panel;
  const src = pn.pads === 'page' ? (S.pages.find((p) => p.id === pn.page) || curPage()).sounds.map((id) => S.sounds[id]).filter(Boolean)
    : Object.values(S.sounds).filter((s) => s.favorite);
  const pads = (src.length ? src : curPage().sounds.map((id) => S.sounds[id]).filter(Boolean)).slice(0, pn.count);
  el.replaceChildren(...[
    h('div', { class: 'row nowrap' },
      h('div', { class: 'brand-mark', style: { width: '26px', height: '26px', borderRadius: '8px' } }, icon('logo')), h('b', {}, 'VoxLab'), h('span', { class: 'spacer' }),
      E.recState !== 'idle' ? h('span', { class: 'rec-pill' }, h('span', { class: 'dot on' }), 'REC') : null,
      btn('', () => act.compact(false), { icon: 'maximize', kind: 'ghost', size: 'sm', aria: 'Exit quick access mode', title: 'Back to the full window' })),
    h('div', { class: 'row' },
      h('button', { type: 'button', class: 'btn' + (E.micOn ? ' live' : ' primary'), onclick: act.toggleMic }, h('span', { class: 'dot' + (E.micOn ? ' on' : '') }), E.micOn ? 'Mic live' : 'Start mic'),
      btn('', act.toggleMute, { icon: E.opts.muted ? 'micOff' : 'mic', kind: E.opts.muted ? 'danger' : '', aria: E.opts.muted ? 'Unmute' : 'Mute' }),
      h('button', { type: 'button', class: 'switch', role: 'switch', 'aria-checked': String(S.audio.changerOn), onclick: act.toggleChanger }, h('span', { class: 'track' }), h('span', { class: 'small' }, 'Changer')),
      h('span', { class: 'talk-dot', 'data-talk': '1' })),
    h('div', { class: 'meter' }, h('i', { 'data-meter': 'in' })), h('div', { class: 'meter' }, h('i', { 'data-meter': 'out' })),
    pn.showPreset ? select('Voice', allPresets().map((p) => [p.id, p.icon + ' ' + p.name]), S.activePreset, (v) => act.applyPreset(v), { bare: true }) : null,
    pn.showMaster ? slider({ label: 'Master volume', value: S.audio.master, min: 0, max: 1.5, step: 0.01, fmt: pctf, onInput: (v) => act.setAudio({ master: v }) }) : null,
    S.audio.mode === 'ptt' ? holdButton() : null,
    h('div', { class: 'board' }, pads.map((s) => makePad(s))),
    btn('Stop all sounds', act.stopAll, { icon: 'stop', kind: 'danger' })].filter(Boolean));
  updatePads();
}

// ---------- ONBOARDING ----------
export function startOnboarding() {
  let step = 0;
  const body = h('div', { class: 'onboard-step' });
  const finish = () => { S.onboarded = true; save(); closeModal(); refresh(); };
  const draw = () => {
    const dots = h('div', { class: 'step-dots' }, [0, 1, 2, 3].map((i) => h('i', { class: i <= step ? 'on' : '' })));
    const nav = (back, next, nextLabel = 'Next', kind = 'primary') => h('div', { class: 'row', style: { marginTop: '6px' } },
      back ? btn('Back', () => { step--; draw(); }, { kind: 'ghost' }) : btn('Skip tour', finish, { kind: 'ghost' }), h('span', { class: 'spacer' }), btn(nextLabel, next, { kind }));
    const steps = [
      () => [h('h2', {}, 'Welcome to VoxLab'),
        h('p', {}, 'Change your voice live, play sounds from your own soundboard, design voices and record, all in one app.'),
        h('ul', { class: 'steps' }, h('li', {}, 'Everything runs on this computer. No account, nothing uploaded.'), h('li', {}, 'Wear headphones so your speakers don\'t echo into the mic.'), h('li', {}, 'This takes about a minute.')),
        nav(false, () => { step++; draw(); }, 'Set up my mic')],
      () => [h('h2', {}, '1. Your microphone'),
        E.micOn ? h('p', {}, 'Talk and watch the Mic meter move.') : h('p', {}, 'VoxLab needs your microphone. Press the button and allow access.'),
        E.micOn ? null : btn('Allow microphone', async () => { await act.startMic(); draw(); }, { kind: 'primary', icon: 'mic' }),
        E.micOn ? deviceSelect('input', 'Microphone') : null,
        meters(),
        nav(true, () => { step++; draw(); })],
      () => [h('h2', {}, '2. Where sound goes'),
        h('p', { class: 'small muted' }, 'For now, keep both on your headphones. To use your voice in Discord later, set Send to to a virtual cable (Settings has a guide).'),
        h('div', { class: 'row', style: { alignItems: 'flex-end' } }, h('div', { style: { flex: 1 } }, deviceSelect('output', 'Send to')), btn('Test', () => E.testTone('routed'), { size: 'sm' })),
        h('div', { class: 'row', style: { alignItems: 'flex-end' } }, h('div', { style: { flex: 1 } }, deviceSelect('monitor', 'Headphones')), btn('Test', () => E.testTone('monitor'), { size: 'sm' })),
        nav(true, () => { step++; act.setAudio({ monitor: true }); draw(); })],
      () => [h('h2', {}, '3. Try a voice'),
        h('p', {}, 'Hear myself is on, so you hear your changed voice. Pick one and say something.'),
        presetChips(['natural', 'deep', 'robot', 'chipmunk', 'monster', 'radio', 'cave']),
        meters(),
        toggle('Keep hearing myself after setup', S.audio.monitor, (v) => act.setAudio({ monitor: v })),
        h('p', { class: 'small muted' }, 'Next: open the Soundboard and press a button, or open Voice Studio to make your own voice.'),
        nav(true, finish, 'Start using VoxLab')],
    ];
    body.replaceChildren(dots, ...steps[step]().filter(Boolean));
    // keep step chips in sync after applying a preset
    body.querySelectorAll('.preset-chip').forEach((c) => c.addEventListener('click', () => setTimeout(draw, 0)));
  };
  modal('Get started', body, [], { onClose: () => { if (!S.onboarded) { S.onboarded = true; save(); } } });
  draw();
}

export const VIEWS = { privacy: viewPrivacy, home: viewHome, changer: viewChanger, board: viewBoard, library: viewLibrary, recorder: viewRecorder, studio: viewStudio, presets: viewPresets, profiles: viewProfiles, settings: viewSettings };

// drag & drop audio files anywhere to import them
let dragDepth = 0, hint = null;
addEventListener('dragenter', (e) => { if (!e.dataTransfer?.types.includes('Files')) return; dragDepth++; if (!hint) { hint = h('div', { class: 'drop-hint' }, 'Drop audio files to add them to "' + curPage().name + '"'); document.body.append(hint); } });
addEventListener('dragleave', (e) => { if (!e.dataTransfer?.types.includes('Files')) return; if (--dragDepth <= 0) { dragDepth = 0; hint?.remove(); hint = null; } });
addEventListener('dragover', (e) => { if (e.dataTransfer?.types.includes('Files')) e.preventDefault(); });
addEventListener('drop', (e) => {
  if (!e.dataTransfer?.files?.length) return;
  e.preventDefault(); dragDepth = 0; hint?.remove(); hint = null;
  importFiles([...e.dataTransfer.files]);
});
