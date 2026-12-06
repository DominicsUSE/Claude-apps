// The privacy check runs here, in the unprivileged app process, on purpose:
// on Windows the daemon itself is exempt from the kill switch firewall (it
// must reach VPN servers), so a check run by the daemon would not see what
// other apps see. Every request below is listed on the app's
// "External services" page and runs only when the user starts the check.
const https = require("https");
const dgram = require("dgram");
const dns = require("dns");

function trace(host) {
  return new Promise(resolve => {
    const req = https.get({ host, path: "/cdn-cgi/trace", timeout: 6000, servername: "one.one.one.one" }, res => {
      let body = "";
      res.on("data", c => (body += c));
      res.on("end", () => {
        const ip = (body.match(/^ip=(.+)$/m) || [])[1];
        resolve(ip ? { ok: true, ip } : { ok: false, error: "unexpected answer" });
      });
    });
    req.on("timeout", () => req.destroy(new Error("timed out")));
    req.on("error", e => resolve({ ok: false, error: e.message }));
  });
}

// A raw DNS query straight to a public resolver, bypassing the system
// resolver. With DNS leak protection it must not get an answer except through
// the tunnel, and through the tunnel it comes from the VPN server.
function directDNS(server) {
  return new Promise(resolve => {
    const sock = dgram.createSocket(server.includes(":") ? "udp6" : "udp4");
    const id = Math.floor(Math.random() * 65535);
    const q = Buffer.concat([
      Buffer.from([id >> 8, id & 255, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0]),
      Buffer.from([7, ...Buffer.from("example"), 3, ...Buffer.from("com"), 0, 0, 1, 0, 1]),
    ]);
    const t = setTimeout(() => { sock.close(); resolve({ answered: false }); }, 3000);
    sock.on("message", () => { clearTimeout(t); sock.close(); resolve({ answered: true }); });
    sock.on("error", e => { clearTimeout(t); sock.close(); resolve({ answered: false, error: e.message }); });
    sock.send(q, 53, server);
  });
}

// Which resolver actually reaches the internet on the user's behalf? Google's
// o-o.myaddr.l.google.com TXT record answers with the address of the
// resolver that asked. Through Halyard it should be the VPN server.
function resolverAddress() {
  return new Promise(resolve => {
    dns.resolveTxt("o-o.myaddr.l.google.com", (err, rec) => {
      if (err) return resolve({ ok: false, error: err.code });
      const flat = rec.flat().join(" ");
      const m = flat.match(/[0-9a-f:.]{7,}/i);
      resolve({ ok: !!m, ip: m && m[0] });
    });
  });
}

async function run(status) {
  const [v4, v6, resolver, direct] = await Promise.all([
    trace("1.1.1.1"), trace("[2606:4700:4700::1111]"), resolverAddress(), directDNS("9.9.9.9"),
  ]);
  const connected = status && status.state === "connected";
  const expected = status && status.expectedExitIP;
  const results = [];
  if (connected && expected) {
    results.push({ check: "Public IPv4 address", pass: v4.ok && v4.ip === expected, detail: v4.ok ? `Websites see ${v4.ip}${v4.ip === expected ? ", the VPN server" : `, expected ${expected}`}` : `Could not reach the test service (${v4.error})` });
  } else {
    results.push({ check: "Public IPv4 address", pass: null, detail: v4.ok ? `Websites see ${v4.ip}` : `Not reachable (${v4.error})` });
  }
  const serverV6 = status && status.server && status.server.ipv6;
  results.push({ check: "IPv6", pass: connected ? (!v6.ok || v6.ip === serverV6) : null,
    detail: v6.ok ? `Websites see IPv6 ${v6.ip}${connected && v6.ip === serverV6 ? ", the VPN server" : ""}` : "No IPv6 traffic gets out except through the tunnel" });
  results.push({ check: "DNS resolver seen by websites", pass: connected && expected ? (resolver.ok && resolver.ip === expected) : null,
    detail: resolver.ok ? `Your DNS queries reach the internet from ${resolver.ip}` : `Lookup failed (${resolver.error})` });
  results.push({ check: "Direct DNS to a public resolver", pass: null,
    detail: direct.answered ? (connected ? "Answered through the tunnel" : "Answered (not protected while disconnected)") : "Blocked" });
  return { at: new Date().toISOString(), connected, results };
}

module.exports = { run };
