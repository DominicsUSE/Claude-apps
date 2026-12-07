// Reads the fuses of the packaged app and fails unless every one that lets
// someone run their own code under Halyard's executable is off (CI runs this
// after building the installer).
const fs = require("fs");
const path = require("path");
const { getCurrentFuseWire, FuseV1Options } = require("@electron/fuses");

const want = {
  RunAsNode: false,
  EnableNodeOptionsEnvironmentVariable: false,
  EnableNodeCliInspectArguments: false,
  EnableEmbeddedAsarIntegrityValidation: true,
  OnlyLoadAppFromAsar: true,
};

(async () => {
  const dir = path.join(__dirname, "dist", "win-unpacked");
  const exe = fs.readdirSync(dir).find(f => f.endsWith(".exe") && !/uninstall/i.test(f));
  const wire = await getCurrentFuseWire(path.join(dir, exe));
  let bad = 0;
  for (const [name, on] of Object.entries(want)) {
    const v = wire[FuseV1Options[name]];
    const isOn = v === "1" || v === 49 || v === true;
    console.log(`${name}: ${isOn ? "on" : "off"}`);
    if (isOn !== on) bad++;
  }
  if (bad) { console.error(`${bad} fuse(s) not set as required`); process.exit(1); }
})().catch(e => { console.error(e); process.exit(1); });
