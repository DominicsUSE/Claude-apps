// VoxLab storage. Everything stays on this computer: settings in localStorage,
// imported sound files and recordings in IndexedDB. Nothing is uploaded anywhere.
const KEY = 'voxlab.state.v1';

export function loadState() {
  try { return JSON.parse(localStorage.getItem(KEY)) || null; } catch { return null; }
}

let timer = null;
export function saveState(state, now = false) {
  clearTimeout(timer);
  const write = () => {
    try { localStorage.setItem(KEY, JSON.stringify(state)); }
    catch (err) { console.error('Could not save settings', err); window.dispatchEvent(new CustomEvent('voxlab-save-error')); }
  };
  if (now) write(); else timer = setTimeout(write, 250);
}

export function clearState() { localStorage.removeItem(KEY); }

let dbp = null;
function db() {
  if (!dbp) {
    dbp = new Promise((resolve, reject) => {
      const req = indexedDB.open('voxlab', 1);
      req.onupgradeneeded = () => {
        const d = req.result;
        if (!d.objectStoreNames.contains('blobs')) d.createObjectStore('blobs');
        if (!d.objectStoreNames.contains('recordings')) d.createObjectStore('recordings', { keyPath: 'id' });
      };
      req.onsuccess = () => resolve(req.result);
      req.onerror = () => reject(req.error);
    });
  }
  return dbp;
}

async function tx(store, mode, fn) {
  const d = await db();
  return new Promise((resolve, reject) => {
    const t = d.transaction(store, mode), s = t.objectStore(store);
    const req = fn(s);
    t.oncomplete = () => resolve(req && req.result);
    t.onerror = () => reject(t.error);
    t.onabort = () => reject(t.error);
  });
}

export const blobs = {
  get: (id) => tx('blobs', 'readonly', (s) => s.get(id)),
  put: (id, blob) => tx('blobs', 'readwrite', (s) => s.put(blob, id)),
  del: (id) => tx('blobs', 'readwrite', (s) => s.delete(id)),
  keys: () => tx('blobs', 'readonly', (s) => s.getAllKeys()),
  clear: () => tx('blobs', 'readwrite', (s) => s.clear()),
};

export const recordings = {
  all: () => tx('recordings', 'readonly', (s) => s.getAll()),
  put: (rec) => tx('recordings', 'readwrite', (s) => s.put(rec)),
  putMany: (list) => tx('recordings', 'readwrite', (s) => { let last = null; for (const r of list) last = s.put(r); return last; }),
  del: (id) => tx('recordings', 'readwrite', (s) => s.delete(id)),
  clear: () => tx('recordings', 'readwrite', (s) => s.clear()),
};

export const uid = () => Math.random().toString(36).slice(2, 10) + Date.now().toString(36).slice(-4);

export function blobToDataURL(blob) {
  return new Promise((resolve, reject) => { const r = new FileReader(); r.onload = () => resolve(r.result); r.onerror = () => reject(r.error); r.readAsDataURL(blob); });
}

export async function dataURLToBlob(url) { return (await fetch(url)).blob(); }
