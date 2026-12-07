// Talks to the Halyard daemon over its local IPC channel (a named pipe on
// Windows, a Unix socket elsewhere). Only the endpoints listed here can be
// reached from the interface: the renderer cannot make arbitrary requests.
//
// The app does not trust whoever answers on the pipe or socket:
// - Every response must carry an Ed25519 signature by the service's IPC
//   identity key, over a fresh nonce, the request, the status and the body.
//   The public key is read from the service's state folder, which only
//   administrators (root) can write.
// - Linux/macOS: the socket, the key and their folders must be owned by
//   root and writable by no one else, so no other user can have created them.
// - Windows: Node cannot ask who serves a named pipe, so the app connects
//   through the bundled halyard.exe ("ipc-stdio"), which refuses a pipe not
//   served by a SYSTEM or elevated process.
// If any check fails, the call fails with an UNTRUSTED error and the
// interface shows no connection state at all.
const http = require("http");
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { spawn } = require("child_process");
const { Duplex } = require("stream");

const WIN = process.platform === "win32";
const PROTOCOL = 1;
const MAX_BODY = 16 << 20;
// DER prefix of an Ed25519 SubjectPublicKeyInfo; the raw 32-byte key follows.
const SPKI_ED25519 = Buffer.from("302a300506032b6570032100", "hex");

const ALLOWED = new Set([
  "GET /v1/status", "GET /v1/servers", "GET /v1/locations/unavailable", "POST /v1/servers/refresh", "POST /v1/servers/probe",
  "POST /v1/connect", "POST /v1/disconnect", "GET /v1/settings", "PUT /v1/settings",
  "POST /v1/networks/trust", "POST /v1/account/login", "POST /v1/account/create",
  "POST /v1/account/logout", "GET /v1/devices", "POST /v1/devices/revoke", "POST /v1/keys/rotate",
  "POST /v1/custom", "DELETE /v1/custom", "POST /v1/speedtest", "GET /v1/speedtest", "GET /v1/diagnostics",
]);

const NOT_RUNNING = "The Halyard service is not running. Reinstall Halyard, or start the \"Halyard VPN\" service in Windows Services.";

function untrusted(why) {
  const e = new Error(`The Halyard service could not prove its identity (${why}). Another program may be pretending to be it, so no connection status is shown. Restart the computer or reinstall Halyard.`);
  e.code = "UNTRUSTED";
  return e;
}

// rootOwned: the path and its folder are owned by root, are not links and
// cannot be written by group or others. Not meaningful on Windows. A socket
// may be group-writable (the "halyard" group connects through it): what
// matters is that only root could create it in its folder.
function rootOwned(p) {
  for (const q of [p, path.dirname(p)]) {
    let st;
    try { st = fs.lstatSync(q); } catch { return false; }
    const mask = q === p && st.isSocket() ? 0o002 : 0o022;
    if (st.isSymbolicLink() || st.uid !== 0 || (st.mode & mask) !== 0) return false;
  }
  return true;
}

function loadKey(keyPath, trusted) {
  if (!trusted(keyPath)) throw untrusted(`${keyPath} is not protected from other users`);
  let raw;
  try { raw = Buffer.from(fs.readFileSync(keyPath, "utf8").trim(), "base64"); }
  catch { throw untrusted("the service's identity key is missing"); }
  if (raw.length !== 32) throw untrusted("the service's identity key is malformed");
  return crypto.createPublicKey({ key: Buffer.concat([SPKI_ED25519, raw]), format: "der", type: "spki" });
}

function signedMessage(nonce, method, p, status, body) {
  const h = body === null ? "stream" : crypto.createHash("sha256").update(body).digest("hex");
  return Buffer.from(`halyard-ipc-v1\n${nonce}\n${method} ${p}\n${status}\n${h}`);
}

function eventMessage(nonce, p, seq, data) {
  const h = crypto.createHash("sha256").update(data).digest("hex");
  return Buffer.from(`halyard-ipc-v1\n${nonce}\nEVENT ${p}\n${seq}\n${h}`);
}

function verify(key, nonce, method, p, res, body) {
  const sig = Buffer.from(String(res.headers["x-halyard-sig"] || ""), "base64");
  return sig.length === 64 && crypto.verify(null, signedMessage(nonce, method, p, res.statusCode, body), key, sig);
}

// createClient builds a client; the defaults are the installed service's.
// Tests pass their own socket, key and ownership check.
function createClient(o = {}) {
  const socket = o.socket || process.env.HALYARD_SOCKET || (WIN ? "\\\\.\\pipe\\halyard" : "/run/halyard/halyard.sock");
  const keyPath = o.keyPath || process.env.HALYARD_IPC_KEY ||
    (WIN ? path.join(process.env.ProgramData || "C:\\ProgramData", "Halyard", "ipc.pub") : "/var/lib/halyard/ipc.pub");
  // Windows: the helper checks both the pipe server (the Halyard service's
  // own process) and that ipc.pub is owned by SYSTEM/Administrators, and
  // refuses to relay otherwise; this side then reports the endpoint as
  // unauthenticated.
  const helper = o.helper !== undefined ? o.helper
    : process.env.HALYARD_IPC_HELPER || (WIN && process.resourcesPath ? path.join(process.resourcesPath, "daemon", "halyard.exe") : null);
  const trusted = o.trusted || (WIN ? () => true : rootOwned);

  // Connection options for one request; throws UNTRUSTED if the endpoint
  // cannot be shown to belong to the service.
  function connection() {
    if (helper) {
      return {
        createConnection: () => {
          const child = spawn(helper, ["ipc-stdio"], { windowsHide: true, stdio: ["pipe", "pipe", "pipe"] });
          // The answer ends only once the helper has exited, so that a
          // helper that refused the pipe is reported as such.
          const d = new Duplex({
            read() {},
            write(c, _enc, cb) { child.stdin.write(c, cb); },
            final(cb) { child.stdin.end(); cb(); },
          });
          let err = "";
          child.stdin.on("error", () => {});
          child.stdout.on("data", c => d.push(c));
          child.stderr.on("data", c => { err += c; });
          child.on("error", e => d.destroy(untrusted(`cannot start ${path.basename(helper)}: ${e.message}`)));
          child.on("close", code => {
            if (!code) return d.push(null);
            d.destroy(/not served by the Halyard service/.test(err) ? untrusted("the pipe is served by another program")
              : /identity key/.test(err) ? untrusted("the service's identity key file is not protected")
              : new Error(NOT_RUNNING));
          });
          d.on("close", () => child.kill());
          return d;
        },
      };
    }
    if (!WIN && !trusted(socket)) {
      if (!fs.existsSync(socket)) { const e = new Error(NOT_RUNNING); e.code = "ENOENT"; throw e; }
      throw untrusted(`${socket} could have been created by another user`);
    }
    return { socketPath: socket };
  }

  // request sends one request and resolves with { res, body } once the
  // response is verified. Streams (stream: true) resolve with the
  // verified response before its body is read.
  function request(method, p, data, { stream = false, timeout = 120000 } = {}) {
    return new Promise((resolve, reject) => {
      let key, conn;
      try { key = loadKey(keyPath, trusted); conn = connection(); } catch (e) { return reject(e); }
      const nonce = crypto.randomBytes(32).toString("base64url");
      const headers = { "X-Halyard-Nonce": nonce, Connection: "close" };
      if (data) Object.assign(headers, { "Content-Type": "application/json", "Content-Length": data.length });
      const req = http.request({ ...conn, method, path: p, headers, timeout: stream ? 0 : timeout }, res => {
        if (stream) {
          if (!verify(key, nonce, method, p, res, null) || !String(res.headers["content-type"]).startsWith("text/event-stream")) {
            res.destroy(); return reject(untrusted("its answer was not signed"));
          }
          return resolve({ res, req, key, nonce });
        }
        const chunks = []; let n = 0;
        res.on("data", c => { n += c.length; if (n > MAX_BODY) res.destroy(new Error("answer too large")); else chunks.push(c); });
        res.on("error", reject);
        res.on("end", () => {
          const body = Buffer.concat(chunks);
          if (!verify(key, nonce, method, p, res, body)) return reject(untrusted("its answer was not signed"));
          resolve({ res, body });
        });
      });
      req.on("error", e => reject(e.code === "UNTRUSTED" ? e : new Error(e.code === "ENOENT" || e.code === "ECONNREFUSED" ? NOT_RUNNING : e.message)));
      req.on("timeout", () => req.destroy(new Error("The Halyard service did not answer in time.")));
      if (data) req.write(data);
      req.end();
    });
  }

  let helloOK = false;
  async function hello() {
    if (helloOK) return;
    const { res, body } = await request("GET", "/v1/hello");
    let h = null;
    try { h = JSON.parse(body.toString()); } catch { /* checked below */ }
    if (res.statusCode !== 200 || !h || h.protocol !== PROTOCOL) {
      const e = new Error(`The Halyard service speaks a different version of the local protocol (${h && h.protocol}; this app: ${PROTOCOL}). Install matching versions of Halyard.`);
      e.code = "PROTOCOL";
      throw e;
    }
    helloOK = true;
  }

  async function call(method, p, body) {
    if (!ALLOWED.has(`${method} ${p}`)) throw new Error("not allowed");
    try {
      await hello();
      const { res, body: raw } = await request(method, p, body === undefined ? null : Buffer.from(JSON.stringify(body)));
      let json = null;
      try { json = JSON.parse(raw.toString() || "null"); } catch { /* not JSON */ }
      if (res.statusCode >= 400) throw new Error((json && json.error) || `daemon returned ${res.statusCode}`);
      return json;
    } catch (e) {
      if (e.code === "UNTRUSTED" || e.message === NOT_RUNNING) helloOK = false;
      throw e;
    }
  }

  // Server-sent status events; reconnects if the daemon restarts. onDown
  // gets the error, so the interface can tell "not running" from
  // "not authenticated".
  function subscribe(onStatus, onDown) {
    let stopped = false, cur = null;
    const retry = e => { if (stopped) return; helloOK = false; onDown(e); setTimeout(open, 1500); };
    const open = async () => {
      if (stopped) return;
      try {
        await hello();
        cur = await request("GET", "/v1/events", null, { stream: true });
      } catch (e) { return retry(e); }
      let buf = "", ended = false, seq = 0;
      const end = () => { if (!ended) { ended = true; retry(new Error(NOT_RUNNING)); } };
      cur.res.setEncoding("utf8");
      cur.res.on("data", c => {
        buf += c;
        if (buf.length > MAX_BODY) return cur.res.destroy();
        let i;
        while ((i = buf.indexOf("\n\n")) >= 0) {
          const ev = buf.slice(0, i); buf = buf.slice(i + 2);
          // Every event must be signed, in order: one that is not means
          // something other than the service is writing to the stream.
          const lines = ev.split("\n");
          const data = (lines.find(l => l.startsWith("data: ")) || "").slice(6);
          const sig = Buffer.from((lines.find(l => l.startsWith("sig: ")) || "").slice(5), "base64");
          if (sig.length !== 64 || !crypto.verify(null, eventMessage(cur.nonce, "/v1/events", seq, Buffer.from(data)), cur.key, sig)) {
            ended = true; cur.res.destroy();
            return retry(untrusted("a status event was not signed"));
          }
          seq++;
          try { onStatus(JSON.parse(data)); } catch { /* ignore */ }
        }
      });
      cur.res.on("end", end);
      cur.res.on("error", end);
      cur.res.on("close", end);
    };
    open();
    return () => { stopped = true; if (cur) cur.req.destroy(); };
  }

  return { call, subscribe, socket };
}

const def = createClient();

module.exports = { call: def.call, subscribe: def.subscribe, SOCKET: def.socket, ALLOWED, PROTOCOL, createClient, rootOwned, signedMessage, eventMessage };
