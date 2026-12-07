// IPC identity: the app must accept only the genuine, signing service.
const test = require("node:test");
const assert = require("node:assert");
const http = require("http");
const fs = require("fs");
const os = require("os");
const path = require("path");
const crypto = require("crypto");
const { createClient, rootOwned, signedMessage, eventMessage } = require("../daemon-client.js");

const dir = fs.mkdtempSync(path.join(os.tmpdir(), "halyard-ipc-"));
let n = 0;
const sock = () => path.join(dir, `s${n++}.sock`);

function keypair() {
  const { publicKey, privateKey } = crypto.generateKeyPairSync("ed25519");
  const raw = Buffer.from(publicKey.export({ format: "jwk" }).x, "base64url");
  return { raw, privateKey };
}

function keyFile(raw) {
  const f = path.join(dir, `k${n++}.pub`);
  fs.writeFileSync(f, raw.toString("base64") + "\n");
  return f;
}

// A stand-in for halyardd. opts: sign (key or null), protocol, tamper.
function service(socket, opts) {
  const s = http.createServer((req, res) => {
    const nonce = req.headers["x-halyard-nonce"];
    const reply = (status, type, body) => {
      const headers = { "Content-Type": type };
      if (opts.sign) {
        const msg = signedMessage(nonce, req.method, req.url, status, type === "text/event-stream" ? null : Buffer.from(body));
        headers["X-Halyard-Sig"] = opts.badSig ? "AAAA" : crypto.sign(null, msg, opts.sign).toString("base64");
      }
      if (type === "text/event-stream") {
        res.writeHead(status, headers);
        const data = `{"state":"connected"}`;
        const sig = opts.sign && !opts.badSig ? crypto.sign(null, eventMessage(nonce, req.url, 0, Buffer.from(data)), opts.sign).toString("base64") : "AAAA";
        res.write(`data: ${opts.tamper ? data.replace("connected", "disconnected") : data}\nsig: ${sig}\n\n`);
        opts.streams && opts.streams.push(res);
        return;
      }
      if (opts.tamper) body = body.replace("connected", "disconnected");
      res.writeHead(status, headers);
      res.end(body);
    };
    if (req.url === "/v1/hello") return reply(200, "application/json", JSON.stringify({ protocol: opts.protocol ?? 1, version: "test" }));
    if (req.url === "/v1/events") return reply(200, "text/event-stream", "");
    if (req.url === "/v1/status") return reply(200, "application/json", `{"state":"connected"}`);
    reply(404, "application/json", `{"error":"nope"}`);
  });
  return new Promise(r => s.listen(socket, () => r(s)));
}

const close = s => new Promise(r => { s.closeAllConnections(); s.close(r); });
const trusted = () => true;

test("genuine service: calls and status events are accepted", async () => {
  const k = keypair(), socket = sock();
  const s = await service(socket, { sign: k.privateKey });
  const c = createClient({ socket, keyPath: keyFile(k.raw), helper: null, trusted });
  assert.deepStrictEqual(await c.call("GET", "/v1/status"), { state: "connected" });
  const got = await new Promise((resolve, reject) => {
    const stop = c.subscribe(st => { stop(); resolve(st); }, e => { stop(); reject(e); });
  });
  assert.strictEqual(got.state, "connected");
  await close(s);
});

test("missing service: reported as not running", async () => {
  const k = keypair();
  const c = createClient({ socket: sock(), keyPath: keyFile(k.raw), helper: null, trusted });
  await assert.rejects(c.call("GET", "/v1/status"), /not running/);
});

test("missing identity key: refused as unauthenticated", async () => {
  const k = keypair(), socket = sock();
  const s = await service(socket, { sign: k.privateKey });
  const c = createClient({ socket, keyPath: path.join(dir, "absent.pub"), helper: null, trusted });
  await assert.rejects(c.call("GET", "/v1/status"), e => e.code === "UNTRUSTED");
  await close(s);
});

for (const [name, opts] of [
  ["unsigned fake server", k => ({ sign: null })],
  ["fake server with its own key", () => ({ sign: keypair().privateKey })],
  ["malformed signature", k => ({ sign: k.privateKey, badSig: true })],
  ["genuine signature, altered body", k => ({ sign: k.privateKey, tamper: true })],
]) {
  test(`${name}: refused, no status shown`, async () => {
    const k = keypair(), socket = sock();
    const s = await service(socket, opts(k));
    const c = createClient({ socket, keyPath: keyFile(k.raw), helper: null, trusted });
    await assert.rejects(c.call("GET", "/v1/status"), e => e.code === "UNTRUSTED");
    let shown = false;
    const down = await new Promise(resolve => { const stop = c.subscribe(() => { shown = true; }, e => { stop(); resolve(e); }); });
    assert.strictEqual(down.code, "UNTRUSTED");
    assert.strictEqual(shown, false, "a status from an unauthenticated endpoint reached the interface");
    await close(s);
  });
}

test("unexpected protocol version: refused", async () => {
  const k = keypair(), socket = sock();
  const s = await service(socket, { sign: k.privateKey, protocol: 2 });
  const c = createClient({ socket, keyPath: keyFile(k.raw), helper: null, trusted });
  await assert.rejects(c.call("GET", "/v1/status"), e => e.code === "PROTOCOL");
  await close(s);
});

test("service restart: events stop, then resume from the restarted service", async () => {
  const k = keypair(), socket = sock(), keyPath = keyFile(k.raw);
  const streams = [];
  let s = await service(socket, { sign: k.privateKey, streams });
  const c = createClient({ socket, keyPath, helper: null, trusted });
  let events = 0, downs = 0;
  await new Promise((resolve, reject) => {
    const t = setTimeout(() => reject(new Error(`events ${events}, downs ${downs}`)), 8000);
    const stop = c.subscribe(async () => {
      events++;
      if (events === 1) { await close(s); s = await service(socket, { sign: k.privateKey, streams }); }
      if (events === 2) { clearTimeout(t); stop(); resolve(); }
    }, () => { downs++; });
  });
  assert.ok(downs >= 1, "the restart was not reported");
  await close(s);
});

test("endpoint not protected from other users: refused", async () => {
  const k = keypair(), socket = sock();
  const s = await service(socket, { sign: k.privateKey });
  const c = createClient({ socket, keyPath: keyFile(k.raw), helper: null, trusted: () => false });
  await assert.rejects(c.call("GET", "/v1/status"), e => e.code === "UNTRUSTED");
  await close(s);
});

test("ownership check: only root-owned, non-writable paths in root-owned folders pass", { skip: process.platform === "win32" }, () => {
  const f = path.join(dir, "owned");
  fs.writeFileSync(f, "x");
  fs.chmodSync(dir, 0o755);
  if (process.getuid() !== 0) {
    assert.strictEqual(rootOwned(f), false, "a file owned by an ordinary user passed");
    return;
  }
  assert.strictEqual(rootOwned(f), true);
  fs.chmodSync(f, 0o666);
  assert.strictEqual(rootOwned(f), false, "world-writable file passed");
  fs.chmodSync(f, 0o644);
  fs.chownSync(f, 65534, 65534);
  assert.strictEqual(rootOwned(f), false, "file owned by nobody passed");
  fs.chownSync(f, 0, 0);
  fs.chmodSync(dir, 0o777);
  assert.strictEqual(rootOwned(f), false, "file in a world-writable folder passed");
  fs.chmodSync(dir, 0o755);
  const l = path.join(dir, "link");
  fs.symlinkSync(f, l);
  assert.strictEqual(rootOwned(l), false, "symlink passed");
});

// The Windows path: requests go through a helper process (halyard.exe
// ipc-stdio). Here a script stands in for it.
test("helper path: works through the helper; a helper that finds a foreign pipe server is refused", { skip: process.platform === "win32" }, async () => {
  const k = keypair(), socket = sock(), keyPath = keyFile(k.raw);
  const s = await service(socket, { sign: k.privateKey });
  const good = path.join(dir, "helper-good");
  fs.writeFileSync(good, `#!${process.execPath}\nconst c=require("net").connect(${JSON.stringify(socket)});process.stdin.pipe(c);c.pipe(process.stdout);c.on("error",()=>process.exit(1));\n`, { mode: 0o755 });
  const bad = path.join(dir, "helper-bad");
  fs.writeFileSync(bad, "#!/bin/sh\necho 'the Halyard pipe is not served by the Halyard service (another program created it); restart the service' >&2\nexit 1\n", { mode: 0o755 });
  const ok = createClient({ socket: "unused", keyPath, helper: good, trusted });
  assert.deepStrictEqual(await ok.call("GET", "/v1/status"), { state: "connected" });
  const no = createClient({ socket: "unused", keyPath, helper: bad, trusted });
  await assert.rejects(no.call("GET", "/v1/status"), e => e.code === "UNTRUSTED");
  // The helper also refuses when ipc.pub is not owned by SYSTEM/Administrators.
  const badKey = path.join(dir, "helper-badkey");
  fs.writeFileSync(badKey, "#!/bin/sh\necho \"the service's identity key (x) is missing or could have been written by an ordinary user; restart the Halyard service\" >&2\nexit 1\n", { mode: 0o755 });
  const nk = createClient({ socket: "unused", keyPath, helper: badKey, trusted });
  await assert.rejects(nk.call("GET", "/v1/status"), e => e.code === "UNTRUSTED");
  await close(s);
});

test.after(() => fs.rmSync(dir, { recursive: true, force: true }));
