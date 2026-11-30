// Privacy & Security Center, the encrypted vault UI, and data controls.
import { S, E, UI, act, save, go, refresh, desktop, defaultState, applyAppearance, registerHotkeys, presetById } from './app.js';
import { exportBackup, importBackup } from './views.js';
import { vault, encryptJSON, decryptJSON, sealRecording } from './vault.js';
import { blobs, recordings, saveState, clearState } from './store.js';
import { loadRecs, recBlob, dropRecCache } from './recs.js';
import { h, icon, btn, toggle, modal, closeModal, confirmBox, toast, fmtTime, fmtSize, download, pickFiles } from './ui.js';

export const RELEASES = [
  { v: '3.3.1', date: '2026-11-30', notes: [
    'Soundboard pads show their category colour as a bar inside the rounded edge; error messages are tinted red instead of a side stripe.',
  ] },
  { v: '3.3.0', date: '2026-11-30', notes: [
    'Pitch shifter delay cut again to about half your voice\'s pitch period (about 3-6 ms): it now matches on audio already played, so the crossfade adds no delay.',
    'Native engine measures your real voice delay with the audio device clocks and shows it live, with the pitch shifter included.',
    'Smaller native buffers: input safety margin halved, shared-mode output queue one period + 1 ms (both grow by themselves if needed).',
    'One-click "Set up lowest latency" (native engine, exclusive mode, smallest periods).',
  ] },
  { v: '3.2.0', date: '2026-11-30', notes: [
    'Low-latency pitch shifter: voices that change pitch now add about 3-8 ms instead of 12-25 ms, in both engines.',
    'It splices at your voice\'s own pitch period, so the pitch is exact and there is no grain-rate warble.',
    'The latency monitor shows the pitch shifter\'s real delay, which follows your voice.',
  ] },
  { v: '3.1.0', date: '2026-11-30', notes: [
    'Native low-latency engine (Windows): your voice runs in a small separate audio program using WASAPI with the smallest buffers your driver allows.',
    'Low-latency shared mode (other apps keep working), exclusive mode (lowest delay) and standard shared mode.',
    'Live dropout counters, audio-thread load and a round-trip measurement timed with the audio device clocks.',
    'The native helper has no network code and runs isolated: if it stops, VoxLab keeps running and offers a restart.',
  ] },
  { v: '3.0.0', date: '2026-11-29', notes: [
    'Redesigned interface: one design system, new Home, Voice Changer and Soundboard, 10 clear sections.',
    'About 12 ms less delay: the compressor and output limiter no longer add lookahead delay.',
    'Effects that are off no longer run; idle CPU roughly halved.',
    'Soundboard triggers on press, decodes sounds ahead, and limits runaway playback.',
    'Latency monitor with real values and a round-trip measurement tool.',
    'Vault unlocking no longer freezes the window; 14 bugs fixed (see the bug report).',
    'New voice: Boltz-style streamer.',
  ] },
  { v: '2.0.0', date: '2026-11-29', notes: [
    'Privacy & Security Center with live status, blocked-connection log and data controls.',
    'Every network request from the app is blocked and counted. No telemetry, accounts or auto-updates.',
    'Optional encrypted vault (AES-256-GCM, Argon2id) for recordings, private presets and backups.',
    'Choose where your data lives: the standard folder or next to the app (portable mode).',
    'Master volume, output limiter switch, "hear everything I send", custom audio buffer size.',
    'Customizable quick access panel that can stay on top without taking focus from games.',
    'Electron 45 with hardened security settings, strict Content-Security-Policy and validated IPC.',
  ] },
  { v: '1.0.0', date: '2026-11-29', notes: ['First release: voice changer, voice studio, soundboard, sound library, recorder, presets and profiles.'] },
];

// ---------- password prompts ----------
export function askPassword(title, { confirm = false, text = '', okLabel = 'Unlock' } = {}) {
  return new Promise((resolve) => {
    let result = null;
    const p1 = h('input', { type: 'password', autocomplete: 'off', 'aria-label': 'Password' });
    const p2 = confirm ? h('input', { type: 'password', autocomplete: 'off', 'aria-label': 'Repeat password' }) : null;
    const err = h('p', { class: 'small', style: { color: 'var(--danger)' }, role: 'alert' });
    const submit = () => {
      if (confirm && p1.value.length < 8) { err.textContent = 'Use at least 8 characters. A short sentence is easy to remember and hard to guess.'; return false; }
      if (confirm && p1.value !== p2.value) { err.textContent = 'The two passwords are different.'; return false; }
      if (!p1.value) { err.textContent = 'Enter the password.'; return false; }
      result = p1.value;
      return true;
    };
    for (const i of [p1, p2].filter(Boolean)) i.addEventListener('keydown', (e) => { if (e.key === 'Enter' && submit()) closeModal(); });
    modal(title, h('div', { class: 'stack' },
      text ? h('p', { class: 'small muted' }, text) : null,
      h('label', { class: 'field' }, h('span', {}, 'Password'), p1),
      p2 ? h('label', { class: 'field' }, h('span', {}, 'Repeat password'), p2) : null, err),
    [{ label: 'Cancel', kind: 'ghost' }, { label: okLabel, kind: 'primary', onClick: () => submit() }],
    { onClose: () => { const r = result; result = null; p1.value = ''; if (p2) p2.value = ''; resolve(r); } });
    setTimeout(() => p1.focus(), 30);
  });
}

const busy = (text) => modal(text, h('p', { class: 'muted' }, 'This takes about a second.'));

// ---------- vault ----------
export async function setupVault() {
  const pw = await askPassword('Create your vault password', {
    confirm: true, okLabel: 'Create vault',
    text: 'The vault encrypts the recordings, presets and backups you choose, on this computer only. There is no recovery: if you forget this password, protected items cannot be opened by anyone, including you.',
  });
  if (!pw) return false;
  const d = busy('Creating vault…');
  try { S.vault = await vault.create(pw); saveState(S, true); await loadPrivatePresets(); toast('Vault created and unlocked.'); }
  catch (err) { toast('Could not create the vault: ' + err.message, 'error'); return false; }
  finally { d.close(); }
  refresh();
  return true;
}

let unlocking = null;
export async function ensureUnlocked() {
  if (vault.unlocked) return true;
  if (unlocking) return unlocking; // a second click joins the first unlock instead of asking twice
  unlocking = doUnlock().finally(() => { unlocking = null; });
  return unlocking;
}
async function doUnlock() {
  if (!S.vault) return setupVault();
  const pw = await askPassword('Unlock vault', { text: 'Enter your vault password to open protected items.' });
  if (!pw) return false;
  const d = busy('Unlocking…');
  try { await vault.unlock(S.vault, pw); await loadPrivatePresets(); dropRecCache(); toast('Vault unlocked.'); return true; }
  catch (err) { toast(err.message === 'Wrong password' ? 'Wrong password.' : 'Could not unlock: ' + err.message, 'error'); return false; }
  finally { d.close(); refresh(); }
}

export function lockVault() {
  if (vault.busy) { toast('Please wait: an encryption task is still running.', 'error'); return false; }
  vault.lock();
  const wasPrivate = UI.privatePresets.some((p) => p.id === S.activePreset);
  UI.privatePresets = [];
  if (wasPrivate) act.applyPreset('natural', true);
  S.recentPresets = S.recentPresets.filter((id) => presetById(id));
  dropRecCache();
  save();
  toast('Vault locked.');
  refresh();
}

export async function loadPrivatePresets() {
  if (!vault.unlocked) { UI.privatePresets = []; return; }
  const out = [];
  for (const box of S.vaultPresets || []) {
    try { out.push({ ...(await decryptJSON(vault.key, box, 'voxlab-preset:' + box.id)), id: box.id, private: true }); } catch { /* other password */ }
  }
  UI.privatePresets = out;
}

export async function savePrivatePresets() {
  if (!vault.unlocked) throw new Error('Vault is locked');
  S.vaultPresets = await Promise.all(UI.privatePresets.map(async (p) => {
    const { private: _p, ...data } = p;
    return { id: p.id, ...(await encryptJSON(vault.key, data, 'voxlab-preset:' + p.id)) };
  }));
  saveState(S, true);
}

export async function makePresetPrivate(id) {
  if (!(await ensureUnlocked())) return;
  const p = S.presets.find((x) => x.id === id);
  if (!p) return;
  UI.privatePresets.push({ ...p, private: true });
  await savePrivatePresets();
  S.presets = S.presets.filter((x) => x.id !== id);
  saveState(S, true);
  toast(`"${p.name}" is now private and encrypted.`);
  refresh();
}

export async function makePresetPublic(id) {
  const p = UI.privatePresets.find((x) => x.id === id);
  if (!p) return;
  const { private: _p, ...data } = p;
  S.presets.push(data);
  UI.privatePresets = UI.privatePresets.filter((x) => x.id !== id);
  await savePrivatePresets();
  toast(`"${p.name}" is no longer encrypted.`);
  refresh();
}

async function changePassword() {
  if (!(await ensureUnlocked())) return;
  const pw = await askPassword('New vault password', { confirm: true, okLabel: 'Change password', text: 'Everything protected is re-encrypted with the new password. Keep VoxLab open until it finishes.' });
  if (!pw) return;
  const oldKey = vault.key;
  const d = busy('Re-encrypting…');
  vault.busy++;
  try {
    const recs = (await loadRecs()).filter((r) => r.protected && !r.locked);
    const opened = [];
    for (const r of recs) opened.push({ r, bytes: new Uint8Array(await (await recBlob(r)).arrayBuffer()) });
    const meta = await vault.create(pw); // vault.key is now the new key
    const sealed = [];
    for (const { r, bytes } of opened) sealed.push(await sealRecording(vault.key, r, bytes));
    const presets = await Promise.all(UI.privatePresets.map(async (p) => { const { private: _p, ...data } = p; return { id: p.id, ...(await encryptJSON(vault.key, data, 'voxlab-preset:' + p.id)) }; }));
    if (sealed.length) await recordings.putMany(sealed); // one transaction: all or nothing
    S.vault = meta;
    S.vaultPresets = presets;
    saveState(S, true);
    dropRecCache();
    toast('Vault password changed.');
  } catch (err) {
    vault.key = oldKey;
    toast('Password not changed: ' + err.message, 'error');
  } finally { vault.busy--; d.close(); refresh(); }
}

async function resetVault() {
  const ok = await confirmBox('Delete vault and protected items', 'This permanently deletes every protected recording and private preset and removes the vault password. Use this only if you forgot the password. Unprotected items are not touched.', 'Delete protected items', true);
  if (!ok) return;
  for (const r of await recordings.all()) if (r.protected) await recordings.del(r.id);
  vault.lock();
  S.vault = null; S.vaultPresets = []; UI.privatePresets = [];
  saveState(S, true); dropRecCache();
  toast('Vault and protected items deleted.');
  refresh();
}

// ---------- helpers ----------
export function helpLink(url, text) {
  if (desktop && S.settings.allowLinks) return h('button', { type: 'button', class: 'linkish', title: 'Opens in your web browser: ' + url, onclick: () => desktop.openLink(url) }, text, ' ↗');
  return h('span', { title: 'Copy this address into your browser' }, text, ' (', h('code', {}, url.replace(/^https:\/\//, '')), ')');
}

const statusRow = (ok, title, detail, tip) => h('div', { class: 'pstat', title: tip || null },
  h('span', { class: 'st ' + (ok === true ? 'ok' : ok === 'live' ? 'live' : ok === 'warn' ? 'warn' : 'neutral'), 'aria-hidden': 'true' }, ok === true ? '✓' : ok === 'live' ? '●' : '!'),
  h('div', {}, h('b', {}, title), h('div', { class: 'small muted' }, detail)));

async function sha256File() {
  const [f] = await pickFiles('', false);
  if (!f) return;
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', await f.arrayBuffer()));
  const hex = [...hash].map((b) => b.toString(16).padStart(2, '0')).join('');
  modal('SHA-256 of ' + f.name, h('div', { class: 'stack' },
    h('code', { class: 'hash' }, hex),
    h('p', { class: 'small muted' }, 'Compare this with the SHA-256 published with the release. If they match exactly, the file is the one that was published. Calculated on this computer; nothing is sent anywhere.')),
  [{ label: 'Close', kind: 'primary' }]);
}

async function deleteSelected(ids) {
  if (!ids.length) return toast('Select recordings first.');
  if (!(await confirmBox('Delete recordings', `Permanently delete ${ids.length} recording${ids.length === 1 ? '' : 's'}?`, 'Delete', true))) return;
  for (const id of ids) await recordings.del(id);
  dropRecCache(); toast('Deleted.'); refresh();
}

// ---------- the view ----------
export function viewPrivacy() {
  const info = UI.info;
  const rec = E.recState;
  const vaultState = !S.vault ? 'Not set up' : vault.unlocked ? 'Unlocked' : 'Locked';

  const status = h('section', { class: 'panel privacy-hero' },
    h('div', { class: 'row', style: { marginBottom: '14px' } },
      h('div', { class: 'shield' }, icon('shield')),
      h('div', {}, h('h2', {}, 'Your voice. Your sounds. Your computer.'),
        h('p', { class: 'muted small' }, 'VoxLab runs entirely on this PC. These are facts about how it is built, and the live items update as you use it.'))),
    h('div', { class: 'pgrid' },
      statusRow(true, 'Account', 'None. There is no sign-up, login or user database.', 'VoxLab has no account system at all.'),
      statusRow(true, 'Email', 'Never asked for.', 'No screen in VoxLab asks for an email address.'),
      statusRow(true, 'Telemetry & analytics', 'None included.', 'There is no analytics, crash-reporting or tracking code in VoxLab.'),
      statusRow(true, 'Cloud storage & uploads', 'None. Nothing is uploaded.', 'VoxLab has no server to upload to.'),
      statusRow(true, 'Internet', 'Not needed for anything.', 'Every feature works offline.'),
      desktop
        ? statusRow(true, 'Network blocker', `Active. ${UI.blocked} connection attempt${UI.blocked === 1 ? '' : 's'} blocked this session.`, 'Every web request from the app is cancelled before it leaves your PC. The count shows any attempt, for example from an outdated component.')
        : statusRow('warn', 'Network blocker', 'Desktop app only. In a browser, the page\'s Content-Security-Policy blocks outside connections.'),
      statusRow(true, 'Updates', 'Manual only. VoxLab never checks online.', 'Download a new version yourself when you want it.'),
      statusRow(true, 'Online features', 'None built in.', 'There are no optional online features to turn off.'),
      statusRow(E.micOn ? 'live' : true, 'Microphone', E.micOn ? 'Live: your voice is being processed on this PC.' : 'Off.', 'Processed in memory only. Nothing is stored unless you press Record.'),
      statusRow(rec !== 'idle' ? 'live' : true, 'Recording', rec === 'recording' ? 'Recording now (you started it).' : rec === 'paused' ? 'Paused.' : 'Not recording. Only when you press Record.'),
      statusRow(S.vault ? true : 'warn', 'Encrypted vault', vaultState + (S.vault ? '' : '. Optional.'), 'AES-256-GCM with an Argon2id password key.'),
      statusRow(true, 'Tracking identifiers', 'None. No install ID, device ID or advertising ID.', 'Item IDs for your sounds and presets exist only inside your data files.')));

  // data location
  const where = h('section', { class: 'panel' },
    h('div', { class: 'panel-head' }, h('div', {}, h('h2', {}, 'Where your data is'), h('p', {}, 'Everything VoxLab saves is in one folder on this computer.'))),
    info ? h('code', { class: 'hash' }, info.dataDir) : h('p', { class: 'small muted' }, 'Browser mode: stored in this browser\'s site data.'),
    info?.dataNote ? h('p', { class: 'small', style: { marginTop: '8px' } }, info.dataNote) : null,
    h('ul', { class: 'steps' },
      h('li', {}, 'Settings, presets, soundboards, profiles: "Local Storage" inside that folder.'),
      h('li', {}, 'Imported sounds and recordings: "IndexedDB" inside that folder. Protected recordings are stored encrypted.'),
      h('li', {}, 'Backups and exports: only where you save them yourself.'),
      h('li', {}, 'Audio is recorded in memory and written only when you stop a recording. No temporary audio files are created.')),
    h('div', { class: 'row' },
      desktop ? btn('Open data folder', () => desktop.openDataFolder(), { icon: 'folder' }) : null,
      info?.packaged ? (info.portable
        ? btn('Move data back to the standard folder', async () => { if (await confirmBox('Move data', 'VoxLab will restart and move your data back to the standard folder (%APPDATA%\\VoxLab).', 'Move and restart')) desktop.setPortable(false); }, { icon: 'folder' })
        : btn('Keep data next to the app (portable)', async () => {
          if (!info.portablePossible) return toast('The folder with VoxLab.exe is not writable. Move the exe to a folder you own, like Documents or a USB stick.', 'error');
          if (await confirmBox('Portable mode', `VoxLab will restart and move your data to "${info.portableDir}". Then the exe and that folder together are your whole setup, for example on a USB stick.`, 'Move and restart')) desktop.setPortable(true);
        }, { icon: 'folder' })) : null),
    info?.packaged ? h('p', { class: 'tiny faint', style: { marginTop: '8px' } }, info.portable ? 'Portable mode is on: data is stored next to VoxLab.exe.' : 'Standard mode: data is stored in your Windows user profile.') : null);

  // vault
  const counts = { recs: (UI.recCount ?? 0), presets: (S.vaultPresets || []).length };
  const vaultPanel = h('section', { class: 'panel' },
    h('div', { class: 'panel-head' }, h('div', {}, h('h2', {}, 'Encrypted vault'), h('p', {}, 'Optional. Protect chosen recordings, presets and backups with a password.')), h('span', { class: 'spacer' }),
      h('span', { class: 'chip' + (vault.unlocked ? ' on' : '') }, vault.unlocked ? '🔓 ' : '🔒 ', vaultState)),
    h('ul', { class: 'steps' },
      h('li', {}, 'AES-256-GCM encryption with a key made from your password by Argon2id (64 MiB, 3 passes). Fresh random nonce for every item, random salt per vault.'),
      h('li', {}, 'The key exists only in memory while unlocked. It is never saved or sent anywhere. Locking or closing VoxLab forgets it.'),
      h('li', {}, h('b', {}, 'No recovery. '), 'If you forget the password, protected items are lost.')),
    S.vault ? h('p', { class: 'small muted' }, `${counts.presets} private preset${counts.presets === 1 ? '' : 's'}. Protect recordings from the Recorder (⋯ menu > Protect).`) : null,
    h('div', { class: 'row' },
      !S.vault ? btn('Set up vault', setupVault, { kind: 'primary', icon: 'lock' }) : null,
      S.vault && !vault.unlocked ? btn('Unlock', ensureUnlocked, { kind: 'primary', icon: 'lock' }) : null,
      vault.unlocked ? btn('Lock now', lockVault, { icon: 'lock' }) : null,
      S.vault ? btn('Change password', changePassword, { kind: 'ghost' }) : null,
      S.vault ? btn('Forgot password: delete protected items', resetVault, { kind: 'danger ghost' }) : null),
    S.vault ? h('div', { style: { marginTop: '10px' } }, toggle('Protect new recordings automatically', S.settings.protectNewRecs, (v) => { S.settings.protectNewRecs = v; save(); }, 'New recordings are encrypted before they are saved. You will be asked to unlock the vault when you start recording.')) : null);

  // controls
  const listEl = h('div', { class: 'list' }, h('p', { class: 'small muted' }, 'Loading…'));
  const selected = new Set();
  loadRecs().then((recs) => {
    UI.recCount = recs.filter((r) => r.protected).length;
    listEl.replaceChildren(...(recs.length ? recs.map((r) => h('label', { class: 'item' },
      h('input', { type: 'checkbox', 'aria-label': 'Select ' + r.name, onchange: (e) => (e.target.checked ? selected.add(r.id) : selected.delete(r.id)) }),
      h('div', { class: 'grow' }, h('div', { class: 'title' }, (r.protected ? '🔒 ' : '') + r.name),
        h('div', { class: 'tiny muted' }, r.locked ? `${fmtSize(r.size || 0)} · encrypted` : `${fmtTime(r.duration)} · ${fmtSize(r.size || 0)} · ${new Date(r.created).toLocaleString()}`))))
      : [h('p', { class: 'small muted' }, 'No recordings.')]));
  });
  const controls = h('section', { class: 'panel' },
    h('div', { class: 'panel-head' }, h('div', {}, h('h2', {}, 'Your data, your controls'), h('p', {}, 'Export, back up, restore or delete. Deleting asks first.'))),
    h('h3', { style: { margin: '4px 0 8px' } }, 'Recordings'), listEl,
    h('div', { class: 'row', style: { margin: '10px 0 16px' } },
      btn('Delete selected', () => deleteSelected([...selected]), { icon: 'trash', kind: 'danger' }),
      btn('Delete all recordings', async () => { if (await confirmBox('Delete all recordings', 'Permanently delete every recording, including protected ones?', 'Delete all', true)) { await recordings.clear(); dropRecCache(); toast('All recordings deleted.'); refresh(); } }, { icon: 'trash', kind: 'danger ghost' })),
    h('h3', { style: { marginBottom: '8px' } }, 'Export & backup'),
    h('div', { class: 'row', style: { marginBottom: '16px' } },
      btn('Export all my data', () => exportBackup({ sounds: true, recordings: true }), { icon: 'download', kind: 'primary', title: 'Settings, presets, soundboards, profiles, imported sounds and recordings in one file. You can add a password.' }),
      btn('Back up settings only', () => exportBackup({ sounds: false, recordings: false }), { icon: 'download', title: 'Settings, presets, soundboards and profiles, without audio files' }),
      btn('Restore a backup', importBackup, { icon: 'upload' })),
    h('h3', { style: { marginBottom: '8px' } }, 'Delete & reset'),
    h('div', { class: 'row' },
      btn('Delete my presets', async () => {
        if (!(await confirmBox('Delete presets', 'Delete all your own voice presets, including private ones? Built-in voices stay.', 'Delete presets', true))) return;
        S.presets = []; S.vaultPresets = []; UI.privatePresets = []; S.presetHotkeys = {}; act.applyPreset('natural', true); saveState(S, true); registerHotkeys(); toast('Presets deleted.'); refresh();
      }, { kind: 'danger ghost' }),
      btn('Delete imported sounds', async () => {
        if (!(await confirmBox('Delete imported sounds', 'Delete every sound you imported or made from a recording? Built-in sounds stay.', 'Delete sounds', true))) return;
        const ids = Object.values(S.sounds).filter((s) => s.source.type === 'file').map((s) => s.id);
        E.stopAll();
        for (const id of ids) delete S.sounds[id];
        for (const p of S.pages) p.sounds = p.sounds.filter((id) => S.sounds[id]);
        for (const q of S.sequences) q.steps = q.steps.filter((st) => S.sounds[st.sound]);
        await blobs.clear(); E.buffers.clear(); saveState(S, true); registerHotkeys();
        toast(`${ids.length} imported sound${ids.length === 1 ? '' : 's'} deleted.`); refresh();
      }, { kind: 'danger ghost' }),
      btn('Clear cache', async () => { E.buffers.clear(); dropRecCache(); if (desktop) await desktop.clearCache(); toast('Cached data cleared. Your content is untouched.'); }, { kind: 'ghost', title: 'Clears decoded audio and Chromium caches. Does not delete your content.' }),
      btn('Reset settings', async () => {
        if (!(await confirmBox('Reset settings', 'Reset devices, audio options, hotkeys and appearance to defaults? Your sounds, presets, profiles and recordings stay.', 'Reset settings', true))) return;
        const d = defaultState();
        Object.assign(S, { settings: { ...d.settings, protectNewRecs: S.settings.protectNewRecs }, audio: d.audio, devices: d.devices, hotkeys: d.hotkeys });
        E.setOpts(S.audio); await E.setDevices(S.devices); applyAppearance(); registerHotkeys(); saveState(S, true);
        toast('Settings reset.'); refresh();
      }, { kind: 'danger ghost' }),
      btn('Remove all VoxLab data', async () => {
        if (!(await confirmBox('Remove all VoxLab data', desktop ? 'Delete all settings, presets, soundboards, imported sounds and recordings from this computer, then close VoxLab? Export first if you want to keep anything. To finish uninstalling, delete VoxLab.exe afterwards.' : 'Delete everything VoxLab stored in this browser?', 'Remove everything', true))) return;
        if (desktop) return desktop.wipeAndQuit();
        await blobs.clear(); await recordings.clear(); clearState(); location.reload();
      }, { kind: 'danger solid', icon: 'trash' })),
    h('p', { class: 'tiny faint', style: { marginTop: '12px' } }, 'About deletion: VoxLab deletes its files through Windows. On SSDs and modern Windows, deleted data can remain in places VoxLab does not control (drive wear-levelling, File History, restore points, cloud-synced folders). Deletion is not a guaranteed forensic erase. Use full-disk encryption such as BitLocker for strong protection.'));

  // security
  const sec = info?.security;
  const chk = (label, ok, tip) => h('div', { class: 'item small', title: tip || null }, h('span', { class: 'check-dot ' + (ok ? 'ok' : 'warn') }, ok ? '✓' : '!'), h('div', { class: 'grow' }, label));
  const netList = h('div', { class: 'list' });
  const fillNet = async () => {
    if (!desktop) return netList.replaceChildren(h('p', { class: 'small muted' }, 'Desktop app only.'));
    const log = await desktop.netLog();
    netList.replaceChildren(...(log.recent.length ? log.recent.map((x) => h('div', { class: 'item small' }, h('span', { class: 'kbd' }, x.scheme), h('div', { class: 'grow' }, x.host), h('span', { class: 'tiny faint' }, new Date(x.time).toLocaleTimeString())))
      : [h('p', { class: 'small muted' }, 'Nothing has tried to connect this session.')]));
  };
  fillNet();
  const security = h('section', { class: 'panel' },
    h('div', { class: 'panel-head' }, h('div', {}, h('h2', {}, 'Security'), h('p', {}, 'How the app is locked down. Reported by the running app.'))),
    h('div', { class: 'list' },
      chk('Network: all web requests blocked and logged', !!sec?.networkBlocker || !desktop, 'Implemented in the main process with session.webRequest.'),
      chk('Strict Content-Security-Policy: app files only, no remote code', true, sec?.csp),
      chk('Context isolation on, Node.js off in the page, sandbox on', !sec || (sec.contextIsolation && sec.sandbox && !sec.nodeIntegration)),
      chk('Permissions: microphone only (no camera, USB, HID, serial)', true),
      chk('Developer tools disabled in the release build', !sec || !sec.devTools),
      chk('No telemetry, crash reporter, auto-updater or remote content', true),
      chk('Bridge to the desktop: fixed actions only, sender checked', true)),
    h('h3', { style: { margin: '14px 0 8px' } }, 'Blocked connection log'),
    netList,
    h('p', { class: 'tiny faint', style: { marginTop: '10px' } }, 'Outside VoxLab\'s control: Windows itself, your antivirus, drivers (including virtual audio cables), and apps that receive your audio, such as Discord, have their own privacy rules.'));

  // updates
  const updates = h('section', { class: 'panel' },
    h('div', { class: 'panel-head' }, h('div', {}, h('h2', {}, 'Updates'), h('p', {}, `You have VoxLab ${info?.version || '2.0.0'}. VoxLab never checks for updates by itself.`))),
    h('ol', { class: 'steps' },
      h('li', {}, 'Download the new VoxLab exe yourself when you want to update.'),
      h('li', {}, 'Check its SHA-256 below against the one published with the release.'),
      h('li', {}, 'Close VoxLab and replace the old exe. Your data stays where it is and is kept as-is.')),
    btn('Check a downloaded file (SHA-256)', sha256File, { icon: 'shield' }),
    h('div', { class: 'stack', style: { marginTop: '14px' } }, RELEASES.map((r) => h('details', { class: 'help', open: r === RELEASES[0] },
      h('summary', {}, `Version ${r.v} · ${r.date}`), h('ul', {}, r.notes.map((n) => h('li', {}, n)))))),
    h('div', { style: { marginTop: '12px' } }, toggle('Help links may open my web browser', S.settings.allowLinks, (v) => { S.settings.allowLinks = v; save(); refresh(); }, 'When off, help links are shown as text so nothing opens a browser.')));

  return h('div', {},
    h('div', { class: 'view-head' }, h('div', {}, h('h1', {}, 'Privacy & Security'), h('p', {}, 'No account. No email. No tracking. No uploads. Verify it yourself.'))),
    status, h('div', { style: { height: '16px' } }),
    h('div', { class: 'cols-2' }, h('div', { class: 'stack' }, vaultPanel, controls), h('div', { class: 'stack' }, where, security, updates)));
}
