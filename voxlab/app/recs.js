// Recording storage. Plain recordings are stored as-is in IndexedDB. Protected recordings are
// stored only as ciphertext: the audio and every detail (name, date, length, folder) are encrypted.
// Audio is never written anywhere else: recording happens in memory and goes straight to storage.
import { recordings } from './store.js';
import { vault, sealRecording, openRecordingMeta, openRecordingAudio } from './vault.js';

let cache = null;
const PLAIN = ['id', 'name', 'created', 'duration', 'size', 'folder', 'source', 'type', 'blob'];
const plain = (r) => Object.fromEntries(PLAIN.map((k) => [k, r[k]]));

export async function loadRecs() {
  const out = [];
  for (const r of await recordings.all()) {
    if (!r.protected) { out.push(r); continue; }
    const locked = { id: r.id, protected: true, locked: true, name: 'Protected recording', size: r.size, created: 0, duration: 0, folder: '', source: '', type: '', _stored: r };
    if (!vault.unlocked) { out.push(locked); continue; }
    try { out.push({ ...(await openRecordingMeta(vault.key, r)), id: r.id, protected: true, locked: false, _stored: r }); }
    catch { out.push({ ...locked, name: 'Protected recording (made with a different password)' }); }
  }
  cache = out.sort((a, b) => (b.created || 0) - (a.created || 0));
  return cache;
}
export const cachedRecs = () => cache;
export const dropRecCache = () => { cache = null; };

export async function recBlob(r) {
  if (!r.protected) return r.blob;
  if (!vault.unlocked || r.locked) throw new Error('Unlock the vault to open this recording.');
  return openRecordingAudio(vault.key, r._stored, r.type);
}

// Save a recording (optionally with new audio). Protected ones are re-encrypted with fresh nonces.
export async function saveRec(r, newAudio = null) {
  if (!r.protected) return recordings.put(plain({ ...r, blob: newAudio || r.blob, size: (newAudio || r.blob).size }));
  if (!vault.unlocked) throw new Error('Unlock the vault first.');
  const audio = newAudio || (await recBlob(r));
  return recordings.put(await sealRecording(vault.key, r, new Uint8Array(await audio.arrayBuffer())));
}

export async function protectRec(r) {
  if (!vault.unlocked) throw new Error('Unlock the vault first.');
  await recordings.put(await sealRecording(vault.key, r, new Uint8Array(await r.blob.arrayBuffer())));
}

export async function unprotectRec(r) {
  const blob = await recBlob(r);
  await recordings.put(plain({ ...r, blob, size: blob.size }));
}
