// VoxLab vault: optional local encryption for recordings, private presets and backups.
//
// Cipher: AES-256-GCM through the browser's built-in WebCrypto (BoringSSL in Chromium/Electron).
// Key derivation: Argon2id (hash-wasm, the reference Argon2 C code compiled to WebAssembly, vendored
// in vendor/argon2.min.js, checked against the RFC 9106 test vector in test/vault.test.cjs).
// Every encryption uses a fresh random 96-bit nonce; every vault and every password-sealed file
// uses its own random 128-bit salt. Each ciphertext is bound to its purpose with associated data,
// so a ciphertext cannot be swapped into another slot. There is no stored key, no master password
// and no recovery: a forgotten password means the protected data cannot be opened.

const enc = new TextEncoder();
const dec = new TextDecoder();

// 64 MiB memory, 3 passes, 1 lane: above the OWASP minimum, about a second on a typical PC.
export const KDF = { alg: 'argon2id', m: 65536, t: 3, p: 1 };
const LIMITS = { m: [8192, 1048576], t: [1, 16], p: [1, 8] };

export const randomBytes = (n) => crypto.getRandomValues(new Uint8Array(n));
export function b64(u8) {
  let s = '';
  for (let i = 0; i < u8.length; i += 0x8000) s += String.fromCharCode.apply(null, u8.subarray(i, i + 0x8000));
  return btoa(s);
}
export const unb64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));

function checkParams(k) {
  if (!k || k.alg !== 'argon2id') throw new Error('Unsupported key derivation');
  for (const [name, [lo, hi]] of Object.entries(LIMITS)) {
    if (!Number.isInteger(k[name]) || k[name] < lo || k[name] > hi) throw new Error('Key derivation settings out of range');
  }
}

// Argon2id runs in a worker when possible (keeps the UI responsive); falls back to this thread.
let worker = null, seq = 0;
const waiting = new Map();
function argon2(password, salt, params) {
  if (typeof Worker !== 'undefined') {
    try {
      if (!worker) {
        worker = new Worker(new URL('kdf-worker.js', import.meta.url));
        worker.onmessage = (e) => { const w = waiting.get(e.data.id); waiting.delete(e.data.id); if (!w) return; e.data.error ? w.reject(new Error(e.data.error)) : w.resolve(e.data.raw); };
        worker.onerror = (e) => { for (const w of waiting.values()) w.reject(new Error(e.message || 'Key worker failed')); waiting.clear(); worker = null; };
      }
      const id = ++seq;
      return new Promise((resolve, reject) => {
        waiting.set(id, { resolve, reject });
        worker.postMessage({ id, password, salt, p: params }, [password.buffer]);
      });
    } catch { /* fall back below */ }
  }
  const argon = globalThis.hashwasm?.argon2id;
  if (!argon) return Promise.reject(new Error('Argon2id is not available'));
  return argon({ password, salt, parallelism: params.p, iterations: params.t, memorySize: params.m, hashLength: 32, outputType: 'binary' });
}

export async function deriveKey(password, salt, params = KDF) {
  checkParams(params);
  if (typeof password !== 'string' || !password) throw new Error('Enter a password');
  if (!(salt instanceof Uint8Array) || salt.length < 16) throw new Error('Bad salt');
  const raw = await argon2(enc.encode(password.normalize('NFC')), salt, params);
  try {
    return await crypto.subtle.importKey('raw', raw, { name: 'AES-GCM' }, false, ['encrypt', 'decrypt']);
  } finally {
    raw.fill(0);
  }
}

export async function encryptBytes(key, bytes, purpose) {
  const iv = randomBytes(12);
  const ct = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: enc.encode(purpose), tagLength: 128 }, key, bytes));
  return { iv, ct };
}

// Throws if the key is wrong or the data was changed.
export async function decryptBytes(key, iv, ct, purpose) {
  return new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv, additionalData: enc.encode(purpose), tagLength: 128 }, key, ct));
}

export const encryptJSON = async (key, obj, purpose) => { const { iv, ct } = await encryptBytes(key, enc.encode(JSON.stringify(obj)), purpose); return { iv: b64(iv), ct: b64(ct) }; };
export const decryptJSON = async (key, box, purpose) => JSON.parse(dec.decode(await decryptBytes(key, unb64(box.iv), unb64(box.ct), purpose)));

// ---------- password-sealed files (encrypted backups) ----------
export async function sealWithPassword(password, bytes, purpose) {
  const salt = randomBytes(16);
  const key = await deriveKey(password, salt);
  const { iv, ct } = await encryptBytes(key, bytes, purpose);
  return { type: 'voxlab-encrypted', version: 1, purpose, cipher: 'AES-256-GCM', kdf: { ...KDF, salt: b64(salt) }, iv: b64(iv), ct: b64(ct) };
}

export async function openWithPassword(password, box) {
  if (box?.type !== 'voxlab-encrypted' || box.version !== 1 || box.cipher !== 'AES-256-GCM') throw new Error('Not a VoxLab encrypted file');
  checkParams(box.kdf);
  const key = await deriveKey(password, unb64(box.kdf.salt), box.kdf);
  try {
    return await decryptBytes(key, unb64(box.iv), unb64(box.ct), box.purpose);
  } catch {
    throw new Error('Wrong password, or the file was changed or damaged');
  }
}

// ---------- the vault (unlocked key kept in memory only) ----------
const CHECK = 'voxlab-vault-check';
export const vault = {
  key: null,
  busy: 0, // operations that need the key right now; locking waits for them
  get unlocked() { return !!this.key; },

  async create(password) {
    const salt = randomBytes(16);
    const key = await deriveKey(password, salt);
    const check = await encryptJSON(key, CHECK, CHECK);
    this.key = key;
    return { version: 1, kdf: { ...KDF, salt: b64(salt) }, check, created: Date.now() };
  },

  async unlock(meta, password) {
    checkParams(meta?.kdf);
    const key = await deriveKey(password, unb64(meta.kdf.salt), meta.kdf);
    let ok = false;
    try { ok = (await decryptJSON(key, meta.check, CHECK)) === CHECK; } catch { ok = false; }
    if (!ok) throw new Error('Wrong password');
    this.key = key;
  },

  lock() { this.key = null; },
};

// Protect a recording: audio and all its details are encrypted; only the id and size stay readable.
export async function sealRecording(key, rec, bytes) {
  const purposeA = 'voxlab-rec-audio:' + rec.id, purposeM = 'voxlab-rec-meta:' + rec.id;
  const { iv, ct } = await encryptBytes(key, bytes, purposeA);
  const meta = await encryptJSON(key, { name: rec.name, created: rec.created, duration: rec.duration, folder: rec.folder, source: rec.source, type: rec.type, size: bytes.length }, purposeM);
  return { id: rec.id, protected: true, iv: b64(iv), data: new Blob([ct]), meta, size: ct.length };
}

export async function openRecordingMeta(key, stored) { return decryptJSON(key, stored.meta, 'voxlab-rec-meta:' + stored.id); }

export async function openRecordingAudio(key, stored, type) {
  const ct = new Uint8Array(await stored.data.arrayBuffer());
  const bytes = await decryptBytes(key, unb64(stored.iv), ct, 'voxlab-rec-audio:' + stored.id);
  return new Blob([bytes], { type: type || 'audio/webm' });
}
