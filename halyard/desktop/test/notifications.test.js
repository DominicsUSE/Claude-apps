// OS notifications end up in a history (Windows Action Center) that the
// app's "no recents" setting cannot clear: they must not say where the
// user connected.
const test = require("node:test");
const assert = require("node:assert");
const fs = require("fs");
const path = require("path");
const { notificationFor } = require("../notifications.js");

const server = (id, city, country, cc) => ({ id, city, countryName: country, country: cc, ipv4: "203.0.113.9" });
const fra = server("de-fra-001", "Frankfurt", "Germany", "DE");
const vno = server("lt-vno-001", "Vilnius", "Lithuania", "LT");
const secrets = ["Frankfurt", "Germany", "de-fra-001", "Vilnius", "Lithuania", "lt-vno-001", "203.0.113.9", "DE", "LT"];

test("notifications never name the server, city or country", () => {
  const cases = [
    [{ state: "connecting" }, { state: "connected", server: fra }],
    [{ state: "disconnected" }, { state: "connected", server: fra, entry: vno }],
    [{ state: "connected", server: fra }, { state: "connected", server: vno }],
    [{ state: "connected", server: fra }, { state: "blocked", error: 'no server for "DE" answers; choose another location' }],
    [{ state: "connecting" }, { state: "error", error: 'no available server matches "lt-vno-001" (Vilnius, Lithuania)' }],
    [{ state: "connected", server: fra }, { state: "disconnected", protections: {} }],
  ];
  let shown = 0;
  for (const [prev, s] of cases) {
    const n = notificationFor(prev, s);
    assert.ok(n, `no notification for ${prev.state} -> ${s.state}`);
    shown++;
    for (const word of secrets) {
      assert.ok(!new RegExp(`\\b${word}\\b`).test(n.title + " " + n.body), `${s.state}: "${n.title}: ${n.body}" contains ${word}`);
    }
  }
  assert.strictEqual(shown, cases.length);
  assert.deepStrictEqual(notificationFor({ state: "connecting" }, { state: "connected", server: fra }), { title: "Connected", body: "Protected: connected to Halyard." });
  assert.strictEqual(notificationFor({ state: "connected", server: fra }, { state: "connected", server: fra }), null);
});

test("main.js builds no notification text of its own", () => {
  const main = fs.readFileSync(path.join(__dirname, "..", "main.js"), "utf8");
  for (const line of main.split("\n").filter(l => l.includes("notify(")))
    assert.doesNotMatch(line, /server|city|country|where/i, line);
  assert.match(main, /notificationFor\(prev, s\)/);
});
