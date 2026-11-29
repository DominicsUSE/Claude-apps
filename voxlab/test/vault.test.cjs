// Verifies the vault crypto in Chromium: Argon2id reference vector, AES-GCM round trips,
// wrong password, tampering, purpose binding, nonce uniqueness and sealed files.
const { chromium } = require('playwright');
const serve = require('./serve.cjs');
(async () => {
  const { server, url } = await serve();
  const browser = await chromium.launch();
  const page = await browser.newPage();
  await page.goto(url + 'vendor/argon2.LICENSE.txt');
  const r = await page.evaluate(async (base) => {
    await new Promise((res, rej) => { const s = document.createElement('script'); s.src = base + 'vendor/argon2.min.js'; s.onload = res; s.onerror = rej; document.head.append(s); });
    const V = await import(base + 'vault.js');
    const out = {};
    const hex = (u8) => [...u8].map((b) => b.toString(16).padStart(2, '0')).join('');
    // Reference vector from the Argon2 reference implementation (phc-winner-argon2 test.c, Argon2id v1.3)
    out.vector = hex(await hashwasm.argon2id({ password: 'password', salt: 'somesalt', iterations: 2, memorySize: 65536, parallelism: 1, hashLength: 32, outputType: 'binary' }));
    const t0 = performance.now();
    const meta = await V.vault.create('correct horse');
    out.kdfMs = Math.round(performance.now() - t0);
    const key = V.vault.key;
    const msg = new TextEncoder().encode('hello vault');
    const a = await V.encryptBytes(key, msg, 'p1');
    out.roundtrip = new TextDecoder().decode(await V.decryptBytes(key, a.iv, a.ct, 'p1'));
    out.ctDiffers = hex(a.ct).includes(hex(msg)) === false;
    try { await V.decryptBytes(key, a.iv, a.ct, 'p2'); out.purposeBound = false; } catch { out.purposeBound = true; }
    const t = a.ct.slice(); t[3] ^= 1;
    try { await V.decryptBytes(key, a.iv, t, 'p1'); out.tamperDetected = false; } catch { out.tamperDetected = true; }
    const ivs = new Set(); for (let i = 0; i < 200; i++) ivs.add(hex((await V.encryptBytes(key, msg, 'p1')).iv));
    out.uniqueNonces = ivs.size === 200;
    V.vault.lock();
    try { await V.vault.unlock(meta, 'wrong'); out.wrongRejected = false; } catch (e) { out.wrongRejected = e.message === 'Wrong password'; }
    await V.vault.unlock(meta, 'correct horse');
    out.unlocks = V.vault.unlocked;
    const meta2 = await V.vault.create('correct horse');
    out.uniqueSalts = meta.kdf.salt !== meta2.kdf.salt;
    const box = await V.sealWithPassword('pw123', new TextEncoder().encode('{"a":1}'), 'voxlab-backup');
    out.sealed = new TextDecoder().decode(await V.openWithPassword('pw123', box));
    try { await V.openWithPassword('nope', box); out.sealWrong = false; } catch { out.sealWrong = true; }
    try { await V.openWithPassword('pw123', { ...box, kdf: { ...box.kdf, m: 99999999 } }); out.dosGuard = false; } catch (e) { out.dosGuard = /range/.test(e.message); }
    const rec = { id: 'r1', name: 'Secret', created: 1, duration: 2, folder: 'General', source: 'mic', type: 'audio/webm' };
    const stored = await V.sealRecording(V.vault.key, rec, new Uint8Array([1, 2, 3, 4]));
    out.recMetaHidden = !JSON.stringify(stored).includes('Secret');
    out.recMeta = (await V.openRecordingMeta(V.vault.key, stored)).name;
    out.recAudio = [...new Uint8Array(await (await V.openRecordingAudio(V.vault.key, stored)).arrayBuffer())].join(',');
    return out;
  }, url);
  await browser.close(); server.close();
  const expect = {
    vector: '09316115d5cf24ed5a15a31a3ba326e5cf32edc24702987c02b6566f61913cf7', roundtrip: 'hello vault', ctDiffers: true, purposeBound: true,
    tamperDetected: true, uniqueNonces: true, wrongRejected: true, unlocks: true, uniqueSalts: true, sealed: '{"a":1}', sealWrong: true, dosGuard: true,
    recMetaHidden: true, recMeta: 'Secret', recAudio: '1,2,3,4',
  };
  const bad = Object.entries(expect).filter(([k, v]) => r[k] !== v);
  if (bad.length) { console.error('VAULT FAIL', bad.map(([k, v]) => `${k}: got ${r[k]}, want ${v}`).join('\n')); process.exit(1); }
  console.log(`VAULT OK (Argon2id 64 MiB took ${r.kdfMs} ms)`);
})().catch((e) => { console.error('FAIL:', e.message); process.exit(1); });
