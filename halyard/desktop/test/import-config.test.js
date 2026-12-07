"use strict";
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { importConfig, elevatedCommand, psQuote } = require("../import-config");

// The file name never becomes PowerShell text: the command is fixed and the
// helper and file reach it through the environment, so a downloaded file
// named with quotes (including typographic ones) cannot inject commands
// (red team C2-1).
test("elevated import command keeps file names out of the script", () => {
  assert.strictEqual(psQuote("O'Brien"), "'O''Brien'");
  for (const q of ["\u2018", "\u2019", "\u201A", "\u201B"]) {
    assert.strictEqual(psQuote(`a${q}b`), `'a${q}${q}b'`);
  }
  const helper = "C:\\Program Files\\Halyard VPN\\resources\\daemon\\halyard.exe";
  for (const file of ["C:\\Users\\O'Brien\\My VPN\\home.conf", "C:\\dl\\vpn\u2019; Start-Process calc; \u2019x.conf", "C:\\dl\\$(calc)`;x.conf"]) {
    const c = elevatedCommand(helper, file);
    assert.ok(!c.command.includes(file) && !c.command.includes("calc"), "file name in the script");
    assert.strictEqual(c.env.HALYARD_IMPORT_FILE, file);
    assert.strictEqual(c.env.HALYARD_IMPORT_HELPER, helper);
    assert.strictEqual(c.command, elevatedCommand(helper, "x").command);
  }
  const { command } = elevatedCommand(helper, "x");
  assert.match(command, /-FilePath \$env:HALYARD_IMPORT_HELPER/);
  assert.match(command, /-Verb RunAs -Wait -PassThru/);
  assert.match(command, /exit \$p\.ExitCode$/);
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
