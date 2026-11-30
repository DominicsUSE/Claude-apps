// VoxLab desktop app (Electron main process).
//
// Privacy architecture, enforced here rather than promised:
//  - Every http(s)/ws(s)/ftp request from the app is cancelled and logged (session.webRequest).
//  - The page is served from the private voxlab:// scheme with a strict Content-Security-Policy.
//  - Chromium background networking (component updates, domain reliability, DNS prefetch) is switched off.
//  - Only microphone access is granted; camera, USB, HID, serial and everything else is denied.
//  - No telemetry, crash reporter, auto-updater or account code exists in this app.
// The page talks to this process only through the small, validated bridge in preload.js.
const { app, BrowserWindow, globalShortcut, ipcMain, Menu, net, protocol, session, shell } = require("electron");
const fs = require("fs");
const path = require("path");
const { spawn } = require("child_process");
const { pathToFileURL } = require("url");

const APP_DIR = path.join(__dirname, "app");
const START = "voxlab://app/index.html";
const CSP = [
  "default-src 'none'", "script-src 'self' 'wasm-unsafe-eval'", "style-src 'self'", "img-src 'self' data: blob:",
  "media-src 'self' blob: data: mediastream:", "connect-src 'self' data: blob:", "worker-src 'self' blob:", "font-src 'self'",
  "object-src 'none'", "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'", "frame-src 'none'", "manifest-src 'none'",
].join("; ");
// Help links the user can choose to open in their own web browser. Nothing else can be opened.
const LINK_HOSTS = new Set(["vb-audio.com", "existential.audio", "github.com"]);

// ---------- switches: sound without a click, no background throttling, no background networking ----------
for (const [k, v] of [
  ["autoplay-policy", "no-user-gesture-required"], ["disable-renderer-backgrounding"], ["disable-background-timer-throttling"],
  ["disable-background-networking"], ["disable-component-update"], ["disable-domain-reliability"], ["dns-prefetch-disable"],
  ["no-pings"], ["disable-breakpad"], ["no-proxy-server"], // no proxy auto-detection, so no "wpad" lookups on the local network ["disable-features", "MediaRouter,DialMediaRouteProvider,AutofillServerCommunication,OptimizationHints,NetworkTimeServiceQuerying,SpareRendererForSitePerProcess"],
]) app.commandLine.appendSwitch(k, v);

protocol.registerSchemesAsPrivileged([
  { scheme: "voxlab", privileges: { standard: true, secure: true, supportFetchAPI: true, stream: true } },
]);

// ---------- where user data lives ----------
// Default: %APPDATA%\VoxLab. Portable mode: a "VoxLab Data" folder next to the exe.
// Moving between the two happens at startup, before anything opens the data files.
const defaultDir = app.getPath("userData");
const exeDir = process.env.PORTABLE_EXECUTABLE_DIR || path.dirname(process.execPath);
const portableDir = path.join(exeDir, "VoxLab Data");
const intentFile = path.join(defaultDir, "move-data.json");
const SKIP = new Set(["SingletonLock", "SingletonCookie", "SingletonSocket", "Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "GrShaderCache", "ShaderCache", "Crashpad", "move-data.json", "lockfile"]);
let dataNote = "";

function copyData(from, to) {
  fs.mkdirSync(to, { recursive: true });
  for (const name of fs.readdirSync(from)) {
    if (SKIP.has(name)) continue;
    fs.cpSync(path.join(from, name), path.join(to, name), { recursive: true, force: true });
  }
}
function emptyDir(dir) {
  for (const name of fs.readdirSync(dir)) fs.rmSync(path.join(dir, name), { recursive: true, force: true });
}
function canWrite(dir) { try { fs.accessSync(dir, fs.constants.W_OK); return true; } catch { return false; } }

function applyDataLocation() {
  if (!app.isPackaged) return;
  try {
    if (fs.existsSync(intentFile)) {
      const { to } = JSON.parse(fs.readFileSync(intentFile, "utf8"));
      fs.rmSync(intentFile, { force: true });
      if (to === "portable" && !fs.existsSync(portableDir)) {
        copyData(defaultDir, portableDir);
        emptyDir(defaultDir); // no second copy of your data stays behind
        dataNote = "Your data was moved next to the app.";
      } else if (to === "default" && fs.existsSync(portableDir)) {
        copyData(portableDir, defaultDir);
        fs.rmSync(portableDir, { recursive: true, force: true });
        dataNote = "Your data was moved back to the standard folder.";
      }
    }
  } catch (err) {
    dataNote = "Moving your data failed: " + err.message + ". Nothing was deleted.";
  }
  if (fs.existsSync(portableDir)) app.setPath("userData", portableDir);
}
applyDataLocation();

if (!app.requestSingleInstanceLock()) app.quit();

// ---------- network blocker ----------
const blocked = [];
let blockedCount = 0;

// Serve app files only; nothing outside the app folder can be reached, and every response carries the CSP.
async function handle(req) {
  const url = new URL(req.url);
  if (url.host !== "app") return new Response("Not found", { status: 404 });
  const file = path.normalize(path.join(APP_DIR, decodeURIComponent(url.pathname)));
  if (!file.startsWith(APP_DIR + path.sep)) return new Response("Not found", { status: 404 });
  const res = await net.fetch(pathToFileURL(file).toString());
  const headers = new Headers({ "Content-Security-Policy": CSP, "X-Content-Type-Options": "nosniff", "Cache-Control": "no-store" });
  const type = res.headers.get("content-type");
  if (type) headers.set("Content-Type", type);
  return new Response(res.body, { status: res.status, headers });
}

let win = null;

// ---------- native low-latency engine (Windows) ----------
// voxlab-audio.exe is a separate process: if native audio code ever crashes, only it stops and VoxLab
// keeps running. It gets one validated command per line and answers with JSON lines. No network code.
const NATIVE_BIN = app.isPackaged ? path.join(process.resourcesPath, "voxlab-audio.exe") : path.join(__dirname, "native", "bin", "voxlab-audio.exe");
const NATIVE_KEYS = new Set(["pitch", "formant", "bass", "treble", "clarity", "eq", "lowCut", "highCut", "distortion", "chorus", "flanger", "echo", "delay", "feedback",
  "reverb", "reverbSize", "compression", "ring", "ringFreq", "whisper", "crush", "volume", "balance", "order", "changerOn", "intensity", "muted", "pttHeld",
  "mode", "vadDb", "noiseReduction", "inputVol", "master", "limiter", "limitDb", "limitRelease", "pitchWindow"]);
let nativeProc = null;
let nativeBuf = "";
const nativeAvailable = () => process.platform === "win32" && fs.existsSync(NATIVE_BIN);
function nativeProcess() {
  if (nativeProc) return nativeProc;
  nativeProc = spawn(NATIVE_BIN, [], { stdio: ["pipe", "pipe", "ignore"], windowsHide: true });
  nativeProc.stdout.setEncoding("utf8");
  nativeProc.stdout.on("data", (d) => {
    nativeBuf += d;
    let i;
    while ((i = nativeBuf.indexOf("\n")) >= 0) {
      const line = nativeBuf.slice(0, i).trim();
      nativeBuf = nativeBuf.slice(i + 1);
      if (!line) continue;
      try { const ev = JSON.parse(line); if (win && !win.isDestroyed()) win.webContents.send("native-event", ev); } catch { /* ignore malformed line */ }
    }
  });
  const proc = nativeProc;
  proc.on("exit", (code) => { if (nativeProc === proc) { nativeProc = null; nativeBuf = ""; } if (win && !win.isDestroyed()) win.webContents.send("native-event", { event: "exit", code }); });
  proc.on("error", (err) => { if (win && !win.isDestroyed()) win.webContents.send("native-event", { event: "error", message: "Could not start the native engine: " + err.message }); });
  return nativeProc;
}
function nativeLine(cmd, args) {
  const isId = (v) => typeof v === "string" && (v === "default" || /^[A-Za-z0-9{}.#_-]{1,200}$/.test(v));
  if (cmd === "devices" || cmd === "stop" || cmd === "ping") return cmd;
  if (cmd === "measure") return "measure " + Math.max(1, Math.min(20, Number(args?.[0]) | 0 || 5));
  if (cmd === "start") {
    const [input, output, mode, period] = Array.isArray(args) ? args : [];
    if (!isId(input) || !isId(output) || !["lowlat", "exclusive", "shared"].includes(mode)) throw new Error("Invalid start arguments");
    return `start ${input} ${output} ${mode} ${Math.max(0, Math.min(4096, Number(period) | 0))}`;
  }
  if (cmd === "set") {
    const pairs = args?.[0];
    if (!pairs || typeof pairs !== "object") throw new Error("Invalid settings");
    const parts = [];
    for (const [k, v] of Object.entries(pairs)) {
      const val = typeof v === "boolean" ? (v ? "1" : "0") : String(v);
      if (!NATIVE_KEYS.has(k) || !/^[A-Za-z0-9.,-]{1,200}$/.test(val)) throw new Error("Invalid setting " + k);
      parts.push(k, val);
    }
    return parts.length ? "set " + parts.join(" ") : null;
  }
  throw new Error("Unknown native command");
}
let fullBounds = null;
let wipeDir = null;

const trusted = (e) => !!e.senderFrame && e.senderFrame.url.startsWith("voxlab://app/");
function handleIpc(channel, fn) {
  ipcMain.handle(channel, (e, ...args) => {
    if (!trusted(e)) throw new Error("Untrusted sender");
    return fn(e, ...args);
  });
}

function openLink(url) {
  try {
    const u = new URL(url);
    if (u.protocol === "https:" && LINK_HOSTS.has(u.hostname.replace(/^www\./, ""))) shell.openExternal(u.toString());
  } catch { /* not a URL */ }
}

function createWindow() {
  win = new BrowserWindow({
    width: 1360,
    height: 880,
    minWidth: 340,
    minHeight: 420,
    title: "VoxLab",
    icon: path.join(APP_DIR, "icon.png"),
    backgroundColor: "#0a0a12",
    autoHideMenuBar: true,
    show: false,
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
      nodeIntegrationInWorker: false,
      sandbox: true,
      webSecurity: true,
      allowRunningInsecureContent: false,
      webviewTag: false,
      spellcheck: false,
      devTools: !app.isPackaged,
      backgroundThrottling: false,
    },
  });
  win.once("ready-to-show", () => win.show());
  // VoxLab never uses peer-to-peer WebRTC; make sure it could not open direct UDP paths anyway.
  win.webContents.setWebRTCIPHandlingPolicy("disable_non_proxied_udp");
  win.webContents.setWindowOpenHandler(() => ({ action: "deny" }));
  win.webContents.on("will-navigate", (ev, url) => { if (!url.startsWith("voxlab://app/")) ev.preventDefault(); });
  win.webContents.on("will-redirect", (ev, url) => { if (!url.startsWith("voxlab://app/")) ev.preventDefault(); });
  win.on("closed", () => { win = null; });
  win.loadURL(START);
}

app.on("web-contents-created", (_e, contents) => {
  contents.on("will-attach-webview", (ev) => ev.preventDefault());
});

app.on("second-instance", () => {
  if (win) { if (win.isMinimized()) win.restore(); win.focus(); }
});

app.whenReady().then(() => {
  const ses = session.defaultSession;
  // Spell check would download dictionaries from a Google server outside session.webRequest.
  // VoxLab has no text to spell-check: switch it off and point any download at a local dead end.
  ses.setSpellCheckerEnabled(false);
  ses.setProxy({ mode: "direct" }); // never look up or contact a proxy
  ses.setSpellCheckerDictionaryDownloadURL("voxlab://app/no-dictionaries/");
  try { ses.setSpellCheckerLanguages([]); } catch { /* not supported on every platform */ }
  protocol.handle("voxlab", handle);
  Menu.setApplicationMenu(null);

  ses.webRequest.onBeforeRequest({ urls: ["http://*/*", "https://*/*", "ws://*/*", "wss://*/*", "ftp://*/*"] }, (details, cb) => {
    blockedCount++;
    let host = "?";
    try { host = new URL(details.url).host; } catch {}
    blocked.unshift({ host, scheme: details.url.split(":")[0], type: details.resourceType, time: Date.now() });
    blocked.length = Math.min(blocked.length, 50);
    if (win) win.webContents.send("net-blocked", blockedCount);
    cb({ cancel: true });
  });

  const ours = (wc) => !!wc && wc.getURL().startsWith("voxlab://app/");
  ses.setPermissionRequestHandler((wc, permission, cb, details) => {
    if (permission === "media") return cb(ours(wc) && (details.mediaTypes || []).length > 0 && details.mediaTypes.every((t) => t === "audio"));
    cb(ours(wc) && permission === "speaker-selection");
  });
  ses.setPermissionCheckHandler((wc, permission) => ours(wc) && ["media", "speaker-selection"].includes(permission));
  ses.setDevicePermissionHandler(() => false);

  handleIpc("hotkeys:set", (_e, list) => {
    globalShortcut.unregisterAll();
    const ok = [];
    const failed = [];
    for (const acc of Array.isArray(list) ? list.slice(0, 200) : []) {
      if (typeof acc !== "string" || acc.length > 40 || !/^[A-Za-z0-9+]+$/.test(acc)) continue;
      try {
        const done = globalShortcut.register(acc, () => win && win.webContents.send("hotkey", acc));
        (done ? ok : failed).push(acc);
      } catch {
        failed.push(acc);
      }
    }
    return { ok, failed };
  });

  handleIpc("compact:set", (_e, opts) => {
    if (!win || typeof opts !== "object" || opts === null) return;
    const on = !!opts.on;
    if (on) {
      if (!fullBounds) fullBounds = win.getBounds();
      if (win.isMaximized()) win.unmaximize();
      win.setSize(380, 620);
      win.setAlwaysOnTop(true, "screen-saver");
      win.setOpacity(Math.min(1, Math.max(0.4, Number(opts.opacity) || 1)));
      win.setFocusable(!opts.noFocus);
    } else {
      win.setFocusable(true);
      win.setOpacity(1);
      win.setAlwaysOnTop(false);
      if (fullBounds) win.setBounds(fullBounds);
      fullBounds = null;
      win.focus();
    }
  });

  handleIpc("app:info", () => ({
    version: app.getVersion(),
    packaged: app.isPackaged,
    dataDir: app.getPath("userData"),
    portable: app.isPackaged && path.resolve(app.getPath("userData")) === path.resolve(portableDir),
    portableDir,
    portablePossible: app.isPackaged && canWrite(exeDir),
    dataNote,
    blockedCount,
    versions: { electron: process.versions.electron, chrome: process.versions.chrome },
    security: {
      contextIsolation: true, sandbox: true, nodeIntegration: false, webSecurity: true, devTools: !app.isPackaged,
      csp: CSP, permissions: "microphone only", networkBlocker: true,
    },
  }));

  handleIpc("net:log", () => ({ count: blockedCount, recent: blocked.slice(0, 50) }));

  handleIpc("data:open-folder", () => shell.openPath(app.getPath("userData")));

  handleIpc("data:set-portable", (_e, on) => {
    if (!app.isPackaged) throw new Error("Only available in the packaged app");
    if (on && !canWrite(exeDir)) throw new Error("The folder with VoxLab.exe is not writable");
    fs.mkdirSync(defaultDir, { recursive: true });
    fs.writeFileSync(intentFile, JSON.stringify({ to: on ? "portable" : "default" }));
    app.relaunch();
    app.exit(0);
  });

  handleIpc("data:clear-cache", async () => {
    await ses.clearCache();
    await ses.clearCodeCaches({});
    await ses.clearStorageData({ storages: ["shadercache", "cachestorage", "serviceworkers"] });
    return true;
  });

  handleIpc("data:wipe", async () => {
    await ses.clearStorageData();
    await ses.clearCache();
    wipeDir = app.getPath("userData");
    globalShortcut.unregisterAll();
    // Delete what can be deleted right now (your content is already cleared above); whatever Chromium
    // still holds open is removed after exit by the helper below.
    for (const name of fs.readdirSync(wipeDir)) {
      try { fs.rmSync(path.join(wipeDir, name), { recursive: true, force: true }); } catch { /* in use until exit */ }
    }
    setImmediate(() => app.quit());
  });

  handleIpc("link:open", (_e, url) => { if (typeof url === "string") openLink(url); });

  handleIpc("native:available", () => nativeAvailable());
  handleIpc("native:cmd", (_e, cmd, args) => {
    if (!nativeAvailable()) throw new Error("The native engine is only available in the Windows app.");
    const line = nativeLine(cmd, args);
    if (line) nativeProcess().stdin.write(line + "\n");
    return true;
  });

  createWindow();
});

app.on("will-quit", () => {
  globalShortcut.unregisterAll();
  if (nativeProc) { try { nativeProc.stdin.write("quit\n"); } catch { /* already gone */ } const p = nativeProc; setTimeout(() => { try { p.kill(); } catch { /* exited */ } }, 1500).unref(); }
});
app.on("window-all-closed", () => app.quit());

// After "Remove all VoxLab data", delete the data folder once this process has released its files.
app.on("quit", () => {
  if (!wipeDir) return;
  const dir = path.resolve(wipeDir);
  if (process.platform === "win32") {
    const quoted = dir.replace(/'/g, "''");
    // Chromium's helper processes can hold files for a moment after VoxLab exits: retry for up to 15 s.
    // Started through "cmd /c start", so the helper is not part of VoxLab's process tree and survives
    // anything that ends that tree. The command is base64-encoded, so no path character can break quoting.
    const script = `for ($i = 0; $i -lt 15; $i++) { Start-Sleep -Seconds 1; Remove-Item -LiteralPath '${quoted}' -Recurse -Force -ErrorAction SilentlyContinue; if (-not (Test-Path -LiteralPath '${quoted}')) { break } }`;
    const encoded = Buffer.from(script, "utf16le").toString("base64");
    spawn("cmd.exe", ["/d", "/c", "start", "", "/b", "powershell.exe", "-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-EncodedCommand", encoded],
      { detached: true, stdio: "ignore", windowsHide: true }).unref();
  } else {
    try { fs.rmSync(dir, { recursive: true, force: true }); } catch { /* best effort */ }
  }
});
