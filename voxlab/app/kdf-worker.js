// Runs Argon2id off the UI thread so unlocking the vault never freezes the window.
// Receives only what it needs (password bytes, salt, cost settings) and returns the derived bytes.
importScripts('vendor/argon2.min.js');
self.onmessage = async (e) => {
  const { id, password, salt, p } = e.data;
  try {
    const raw = await self.hashwasm.argon2id({ password, salt, parallelism: p.p, iterations: p.t, memorySize: p.m, hashLength: 32, outputType: 'binary' });
    password.fill(0);
    self.postMessage({ id, raw }, [raw.buffer]);
  } catch (err) {
    self.postMessage({ id, error: String(err && err.message || err) });
  }
};
