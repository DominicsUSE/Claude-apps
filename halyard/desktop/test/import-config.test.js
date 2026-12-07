"use strict";
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { importConfig, elevatedCommand, psQuote } = require("../import-config");

// The elevated command must keep a file name with spaces or apostrophes as
// one argument, and nothing in it can end the PowerShell string.
test("elevated import command quotes the helper and the file", () => {
  assert.strictEqual(psQuote("O'Brien"), "'O''Brien'");
  const c = elevatedCommand("C:\\Program Files\\Halyard VPN\\resources\\daemon\\halyard.exe", "C:\\Users\\O'Brien\\My VPN\\home.conf");
  assert.match(c, /-FilePath 'C:\\Program Files\\Halyard VPN\\resources\\daemon\\halyard\.exe'/);
  assert.match(c, /-ArgumentList @\('import', '"C:\\Users\\O''Brien\\My VPN\\home\.conf"'\)/);
  assert.match(c, /-Verb RunAs -Wait -PassThru/);
  assert.match(c, /exit \$p\.ExitCode$/);
});

test("import posts the chosen file to the service (outside Windows)", { skip: process.platform === "win32" }, async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "hy-"));
  const f = path.join(dir, "a.conf");
  fs.writeFileSync(f, "[Interface]\n");
  const calls = [];
  const daemon = { call: async (...a) => { calls.push(a); } };
  const r = await importConfig({ dialog: { showOpenDialog: async () => ({ canceled: false, filePaths: [f] }) }, win: null, daemon, fs });
  assert.deepStrictEqual(r, { ok: true });
  assert.deepStrictEqual(calls, [["POST", "/v1/custom", { Config: "[Interface]\n" }]]);
  const big = path.join(dir, "big.conf");
  fs.writeFileSync(big, Buffer.alloc(70 * 1024));
  const r2 = await importConfig({ dialog: { showOpenDialog: async () => ({ canceled: false, filePaths: [big] }) }, win: null, daemon, fs });
  assert.strictEqual(r2.ok, false);
  const r3 = await importConfig({ dialog: { showOpenDialog: async () => ({ canceled: true, filePaths: [] }) }, win: null, daemon, fs });
  assert.deepStrictEqual(r3, { canceled: true });
  fs.rmSync(dir, { recursive: true });
});
