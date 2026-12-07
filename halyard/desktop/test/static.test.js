// Static checks on the desktop app's security boundaries.
const test = require("node:test");
const assert = require("node:assert");
const fs = require("fs");
const path = require("path");
const root = path.join(__dirname, "..");
const read = f => fs.readFileSync(path.join(root, f), "utf8");

test("the page may only reach whitelisted daemon endpoints", async () => {
  const { ALLOWED, call } = require("../daemon-client.js");
  for (const e of ALLOWED) assert.match(e, /^(GET|POST|PUT|DELETE) \/v1\/[a-z/]+$/, e);
  await assert.rejects(call("GET", "/v1/../etc/passwd"), /not allowed/);
  await assert.rejects(call("POST", "/v1/anything"), /not allowed/);
  // Every endpoint the interface uses must be whitelisted (and nothing else needed).
  const used = [...read("app/app.js").matchAll(/api\("([A-Z]+)", "([^"]+)"/g)].map(m => `${m[1]} ${m[2]}`);
  for (const u of used) assert.ok(ALLOWED.has(u), `app.js uses ${u}, which is not whitelisted`);
});

test("strict content security policy: no remote code, styles, fonts or connections", () => {
  const csp = read("app/index.html").match(/Content-Security-Policy" content="([^"]+)"/)[1];
  assert.match(csp, /default-src 'self'/);
  assert.match(csp, /connect-src 'none'/);
  assert.doesNotMatch(csp, /unsafe-inline|unsafe-eval|https?:/);
});

test("renderer is sandboxed and isolated", () => {
  const main = read("main.js");
  for (const want of ["contextIsolation: true", "sandbox: true", "nodeIntegration: false", '"will-navigate"', "setWindowOpenHandler"])
    assert.ok(main.includes(want), want);
});

test("interface ships no trackers or remote resources", () => {
  for (const f of ["app/index.html", "app/app.js", "app/styles.css"]) {
    const s = read(f);
    assert.doesNotMatch(s, /<script[^>]+src="https?:|url\(https?:|googletagmanager|google-analytics|gtag\(|sentry|segment\.io|mixpanel|amplitude/i, f);
  }
});

test("preload exposes only a fixed bridge", () => {
  const p = read("preload.js");
  const keys = [...p.matchAll(/^\s{2}(\w+):/gm)].map(m => m[1]).sort();
  assert.deepStrictEqual(keys, ["call", "importConfig", "leakTest", "onDaemonDown", "onStatus", "openRecoveryGuide", "setTheme", "settingsChanged"]);
});

// Halyard checks signatures, not claims. The interface must not present an
// operator's statement (location, RAM-only, provider) as verified, and must
// say what backs each location.
test("no unverified claim is presented as verified", () => {
  const s = read("app/app.js") + read("app/index.html");
  assert.doesNotMatch(s, /Verified RAM-only|verified diskless|independently verified|Every location is a physical server/i);
  assert.match(s, /as declared by the operator \(not verified\)/);
  for (const basis of ["operator", "provider", "independent", "unknown"]) assert.match(read("app/app.js"), new RegExp(`\\b${basis}: \\[`), basis);
  assert.match(read("app/app.js"), /uncertified/);
});
