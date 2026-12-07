"use strict";
// Importing your own WireGuard configuration. The file is chosen here, in
// the main process. On Windows the import runs as an elevated
// `halyard.exe import FILE`: any interactive user can talk to the service,
// and a custom configuration sends every user's traffic to a server nobody
// certified, so the service accepts it only from an administrator. Windows
// shows its own approval prompt. The file is read by the elevated helper
// from where the user keeps it; no copy of its private key is written.
const path = require("path");
const { spawn } = require("child_process");

const WIN = process.platform === "win32";

// psQuote returns s as a PowerShell single-quoted string. PowerShell also
// treats the typographic quotes U+2018..U+201B as single quotes, and file
// names may contain them, so they are doubled as well.
function psQuote(s) { return "'" + String(s).replace(/['\u2018\u2019\u201A\u201B]/g, "$&$&") + "'"; }

// ELEVATED is the fixed PowerShell command that runs the helper elevated
// and exits with its exit code. The helper and the file name reach it in
// environment variables, never as script text: a file name the user
// downloaded cannot inject PowerShell (red team C2-1).
const ELEVATED = `$p = Start-Process -FilePath $env:HALYARD_IMPORT_HELPER -ArgumentList @('import', ('"' + $env:HALYARD_IMPORT_FILE + '"')) -Verb RunAs -Wait -PassThru -WindowStyle Hidden; exit $p.ExitCode`;

// elevatedCommand returns the command and the environment it runs with.
function elevatedCommand(helper, file) {
  return { command: ELEVATED, env: { HALYARD_IMPORT_HELPER: String(helper), HALYARD_IMPORT_FILE: String(file) } };
}

function runElevated(helper, file) {
  return new Promise(resolve => {
    const ps = path.join(process.env.SystemRoot || "C:\\Windows", "System32", "WindowsPowerShell", "v1.0", "powershell.exe");
    const { command, env } = elevatedCommand(helper, file);
    const c = spawn(ps, ["-NoProfile", "-NonInteractive", "-Command", command], { windowsHide: true, env: { ...process.env, ...env } });
    let err = "";
    c.stderr.on("data", d => { err += d; });
    c.on("error", e => resolve({ ok: false, error: e.message }));
    c.on("close", code => resolve(code === 0 ? { ok: true }
      : { ok: false, error: /canceled by the user/i.test(err) ? "Administrator approval was declined; nothing was imported." : "The import did not complete (the configuration may be invalid, or administrator approval was declined)." }));
  });
}

async function importConfig({ dialog, win, daemon, fs, helper }) {
  const r = await dialog.showOpenDialog(win, { title: "Import a WireGuard configuration", properties: ["openFile"], filters: [{ name: "WireGuard configuration", extensions: ["conf"] }] });
  if (r.canceled || !r.filePaths.length) return { canceled: true };
  const file = r.filePaths[0];
  const st = fs.statSync(file);
  if (!st.isFile() || st.size > 64 * 1024) return { ok: false, error: "That file is too large to be a WireGuard config." };
  if (WIN) {
    const h = helper || path.join(process.resourcesPath, "daemon", "halyard.exe");
    return runElevated(h, file);
  }
  try {
    await daemon.call("POST", "/v1/custom", { Config: fs.readFileSync(file, "utf8") });
    return { ok: true };
  } catch (e) { return { ok: false, error: e.message }; }
}

module.exports = { importConfig, elevatedCommand, psQuote };
