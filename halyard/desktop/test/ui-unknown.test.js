"use strict";
// Renders the real interface in a browser with a stand-in for the preload
// API. Skipped where Playwright is not installed.
const test = require("node:test");
const assert = require("node:assert");
const path = require("node:path");

let playwright = null;
try { playwright = require("playwright"); } catch { /* not installed */ }

// After the service stops answering (or cannot be verified), the page must
// not keep showing protections or a login prompt from earlier answers.
test("unknown state shows no cached protections", { skip: !playwright && "playwright not installed" }, async () => {
  const browser = await playwright.chromium.launch();
  try {
    const page = await browser.newPage();
    await page.addInitScript(() => {
      const settings = { killSwitch: "always", dnsBlocking: 1, theme: "system", exclude: [], trustedNetworks: [], favorites: [], recents: [] };
      const status = { state: "disconnected", protections: {}, version: "test" };
      const data = { "/v1/settings": settings, "/v1/status": status, "/v1/servers": [] };
      window.halyard = {
        call: async (_m, p) => ({ ok: true, data: data[p] ?? {} }),
        onStatus() {}, onDaemonDown(cb) { window.__down = cb; },
        settingsChanged() {}, setTheme() {}, leakTest: async () => ({}), openRecoveryGuide() {},
      };
    });
    const errors = [];
    page.on("pageerror", e => errors.push(e.message));
    await page.goto("file://" + path.join(__dirname, "..", "app", "index.html"));
    await page.waitForFunction(() => document.querySelector("#h-prot").textContent.includes("Always"));
    await page.evaluate(() => window.__down({ untrusted: true, message: "could not prove its identity" }));
    const prot = await page.textContent("#h-prot");
    assert.doesNotMatch(prot, /Always|ready|Kill switch/, prot);
    assert.match(prot, /Unknown/);
    assert.strictEqual(await page.textContent("#h-target"), "");
    assert.strictEqual(await page.textContent("#h-place"), "Status unknown");
    assert.deepStrictEqual(errors, []);
  } finally {
    await browser.close();
  }
});
