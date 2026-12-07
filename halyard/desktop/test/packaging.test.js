"use strict";
const test = require("node:test");
const assert = require("node:assert");
const pkg = require("../package.json");

// The packaged executable must not run code other than Halyard's own:
// ELECTRON_RUN_AS_NODE, NODE_OPTIONS and --inspect would let anyone run
// arbitrary JavaScript under Halyard's name (red team C2-5). CI also reads
// the fuses of the built executable (check-fuses.js).
test("electron fuses lock the executable to the packaged app", () => {
  const f = pkg.build.electronFuses;
  assert.ok(f, "no electronFuses in the build config");
  assert.strictEqual(f.runAsNode, false);
  assert.strictEqual(f.enableNodeOptionsEnvironmentVariable, false);
  assert.strictEqual(f.enableNodeCliInspectArguments, false);
  assert.strictEqual(f.onlyLoadAppFromAsar, true);
  assert.strictEqual(f.enableEmbeddedAsarIntegrityValidation, true);
});

// The kill-switch recovery guide the app opens must be shipped (C2-9).
test("recovery guide is packaged", () => {
  assert.ok(pkg.build.extraResources[0].filter.includes("RECOVERY.txt"));
});
