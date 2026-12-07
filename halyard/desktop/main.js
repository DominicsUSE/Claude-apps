// Halyard VPN desktop app (unprivileged). All VPN work happens in the
// Halyard service (halyardd); this process shows its state and sends it
// commands over a local pipe. It makes no network requests of its own except
// the privacy check, and only when the user runs it.
const { app, BrowserWindow, ipcMain, Tray, Menu, Notification, nativeImage, nativeTheme, session, shell, dialog } = require("electron");
const path = require("path");
const fs = require("fs");
const { importConfig } = require("./import-config");
const daemon = require("./daemon-client");
const leaktest = require("./leaktest");

let win = null, tray = null, last = null, settings = null, quitting = false;

if (!app.requestSingleInstanceLock()) app.quit();
app.on("second-instance", () => showWindow());

function showWindow() {
  if (!win) return createWindow();
  if (win.isMinimized()) win.restore();
  win.show(); win.focus();
}

function createWindow() {
  win = new BrowserWindow({
    width: 1040, height: 700, minWidth: 820, minHeight: 560,
    title: "Halyard VPN", show: false, autoHideMenuBar: true,
    backgroundColor: nativeTheme.shouldUseDarkColors ? "#151b22" : "#f3f5f6",
    icon: path.join(__dirname, "app", "icon.png"),
    webPreferences: { preload: path.join(__dirname, "preload.js"), contextIsolation: true, sandbox: true, nodeIntegration: false, spellcheck: false, devTools: !app.isPackaged },
  });
  win.loadFile(path.join(__dirname, "app", "index.html"));
  win.once("ready-to-show", () => win.show());
  // Closing the window keeps the app in the tray: the VPN keeps running.
  win.on("close", e => { if (!quitting) { e.preventDefault(); win.hide(); } });
  win.on("closed", () => (win = null));
  win.webContents.on("will-navigate", e => e.preventDefault());
  win.webContents.setWindowOpenHandler(() => ({ action: "deny" }));
}

const STATE_TEXT = { unknown: "Status unknown", connected: "Connected", connecting: "Connecting", reconnecting: "Reconnecting", disconnected: "Disconnected", blocked: "Blocking traffic", error: "Not connected" };

function notify(title, body) {
  if (settings && settings.notifications === false) return;
  if (Notification.isSupported()) new Notification({ title, body, silent: true }).show();
}

function onStatus(s) {
  const prev = last;
  last = s;
  if (win) win.webContents.send("status", s);
  updateTray();
  if (!prev || prev.state === s.state) {
    if (prev && s.state === "connected" && prev.server && s.server && prev.server.id !== s.server.id)
      notify("Server changed", `Now connected to ${s.server.city}, ${s.server.countryName}.`);
    return;
  }
  const where = s.server ? `${s.server.city}, ${s.server.countryName}` : "your server";
  if (s.state === "connected") notify("Connected", `Your traffic now goes through ${where}.`);
  else if (s.state === "blocked") notify("Kill switch is blocking traffic", s.error || "The VPN is not connected, so internet traffic is blocked to keep it private.");
  else if (s.state === "error") notify("Could not connect", s.error || "The VPN connection failed.");
  else if (s.state === "disconnected" && prev.state === "connected") notify("Disconnected", s.protections && s.protections.blocking ? "Traffic stays blocked (kill switch: always)." : "Your traffic is no longer protected by the VPN.");
}

function trayIcon(state) {
  const color = state === "connected" ? "#2f8f7d" : state === "blocked" || state === "error" ? "#c26a1a" : "#8a96a3";
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect x="14" y="3" width="4" height="26" rx="2" fill="${color}"/><path d="M18 6 L28 22 L18 22 Z" fill="${color}"/></svg>`;
  return nativeImage.createFromDataURL("data:image/svg+xml;base64," + Buffer.from(svg).toString("base64")).resize({ width: 16, height: 16 });
}

function updateTray() {
  if (!tray) return;
  const s = last || { state: "disconnected" };
  tray.setImage(trayIcon(s.state));
  const where = s.server ? ` (${s.server.city})` : "";
  tray.setToolTip(`Halyard VPN: ${STATE_TEXT[s.state] || s.state}${where}`);
  const busy = s.state === "connecting" || s.state === "reconnecting";
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: `${STATE_TEXT[s.state] || s.state}${where}`, enabled: false },
    { type: "separator" },
    s.state === "connected" || busy
      ? { label: "Disconnect", click: () => daemon.call("POST", "/v1/disconnect").catch(e => notify("Disconnect failed", e.message)) }
      : { label: "Quick connect", click: () => daemon.call("POST", "/v1/connect", { target: "", custom: false }).catch(() => {}) },
    { label: "Open Halyard", click: showWindow },
    { type: "separator" },
    { label: "Quit Halyard", click: () => { quitting = true; app.quit(); } },
  ]));
}

app.whenReady().then(() => {
  // Strict content policy: no remote code, no remote requests from the page.
  session.defaultSession.webRequest.onHeadersReceived((d, cb) => cb({ responseHeaders: { ...d.responseHeaders,
    "Content-Security-Policy": ["default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"] } }));
  session.defaultSession.setPermissionRequestHandler((_wc, _perm, cb) => cb(false));

  ipcMain.handle("daemon", async (_e, method, p, body) => {
    try { return { ok: true, data: await daemon.call(method, p, body) }; }
    catch (e) { return { ok: false, error: e.message }; }
  });
  ipcMain.handle("import-config", () => importConfig({ dialog, win, daemon, fs }));
  ipcMain.handle("leaktest", async () => leaktest.run(last));
  ipcMain.handle("theme", (_e, t) => { nativeTheme.themeSource = ["light", "dark", "system"].includes(t) ? t : "system"; });
  ipcMain.handle("settings-changed", (_e, s) => { settings = s; });
  ipcMain.handle("open-recovery-guide", () => shell.openPath(path.join(process.resourcesPath || __dirname, "daemon", "RECOVERY.txt")));

  tray = new Tray(trayIcon("disconnected"));
  tray.on("click", showWindow);
  updateTray();
  createWindow();
  daemon.call("GET", "/v1/settings").then(s => { settings = s; nativeTheme.themeSource = s.theme; }).catch(() => {});
  // Service gone or not authenticated: forget the last state, so neither
  // the tray nor the window keeps showing "Connected".
  daemon.subscribe(onStatus, e => {
    last = { state: "unknown" };
    updateTray();
    if (win) win.webContents.send("daemon-down", { untrusted: e && e.code === "UNTRUSTED", message: e ? e.message : "" });
  });
});

app.on("window-all-closed", e => e.preventDefault());
app.on("before-quit", () => (quitting = true));
