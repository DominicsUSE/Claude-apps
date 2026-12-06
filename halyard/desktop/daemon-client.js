// Talks to the Halyard daemon over its local IPC channel (a named pipe on
// Windows, a Unix socket elsewhere). Only the endpoints listed here can be
// reached from the interface: the renderer cannot make arbitrary requests.
const http = require("http");

const SOCKET = process.env.HALYARD_SOCKET || (process.platform === "win32" ? "\\\\.\\pipe\\halyard" : "/run/halyard/halyard.sock");

const ALLOWED = new Set([
  "GET /v1/status", "GET /v1/servers", "GET /v1/locations/unavailable", "POST /v1/servers/refresh", "POST /v1/servers/probe",
  "POST /v1/connect", "POST /v1/disconnect", "GET /v1/settings", "PUT /v1/settings",
  "POST /v1/networks/trust", "POST /v1/account/login", "POST /v1/account/create",
  "POST /v1/account/logout", "GET /v1/devices", "POST /v1/devices/revoke", "POST /v1/keys/rotate",
  "POST /v1/custom", "DELETE /v1/custom", "POST /v1/speedtest", "GET /v1/speedtest", "GET /v1/diagnostics",
]);

function call(method, path, body) {
  if (!ALLOWED.has(`${method} ${path}`)) return Promise.reject(new Error("not allowed"));
  return new Promise((resolve, reject) => {
    const data = body === undefined ? null : Buffer.from(JSON.stringify(body));
    const req = http.request({ socketPath: SOCKET, method, path, headers: { "Content-Type": "application/json", ...(data ? { "Content-Length": data.length } : {}) }, timeout: 120000 }, res => {
      const chunks = [];
      res.on("data", c => chunks.push(c));
      res.on("end", () => {
        let json = null;
        try { json = JSON.parse(Buffer.concat(chunks).toString() || "null"); } catch { /* not JSON */ }
        if (res.statusCode >= 400) reject(new Error((json && json.error) || `daemon returned ${res.statusCode}`));
        else resolve(json);
      });
    });
    req.on("error", e => reject(new Error(e.code === "ENOENT" || e.code === "ECONNREFUSED"
      ? "The Halyard service is not running. Reinstall Halyard, or start the \"Halyard VPN\" service in Windows Services."
      : e.message)));
    req.on("timeout", () => req.destroy(new Error("The Halyard service did not answer in time.")));
    if (data) req.write(data);
    req.end();
  });
}

// Server-sent status events; reconnects if the daemon restarts.
function subscribe(onStatus, onDown) {
  let stopped = false, req = null;
  const open = () => {
    if (stopped) return;
    req = http.get({ socketPath: SOCKET, path: "/v1/events" }, res => {
      let buf = "";
      res.setEncoding("utf8");
      res.on("data", c => {
        buf += c;
        let i;
        while ((i = buf.indexOf("\n\n")) >= 0) {
          const ev = buf.slice(0, i); buf = buf.slice(i + 2);
          const line = ev.split("\n").find(l => l.startsWith("data: "));
          if (line) { try { onStatus(JSON.parse(line.slice(6))); } catch { /* ignore */ } }
        }
      });
      res.on("end", () => { onDown(); setTimeout(open, 1500); });
    });
    req.on("error", () => { onDown(); setTimeout(open, 1500); });
  };
  open();
  return () => { stopped = true; if (req) req.destroy(); };
}

module.exports = { call, subscribe, SOCKET, ALLOWED };
