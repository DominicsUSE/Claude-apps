// VoxLab desktop app: one window around the VoxLab page, plus the things a web page can't do:
// microphone access without prompts, global hotkeys that work inside games, and an
// always-on-top quick access window.
const { app, BrowserWindow, globalShortcut, ipcMain, Menu, net, protocol, session, shell } = require("electron");
const path = require("path");
const { pathToFileURL } = require("url");

const APP_DIR = path.join(__dirname, "app");
const START = "voxlab://app/index.html";

// Sound must play without a click first, and audio keeps running when the window is in the background.
app.commandLine.appendSwitch("autoplay-policy", "no-user-gesture-required");
app.commandLine.appendSwitch("disable-renderer-backgrounding");
app.commandLine.appendSwitch("disable-background-timer-throttling");

protocol.registerSchemesAsPrivileged([
  { scheme: "voxlab", privileges: { standard: true, secure: true, supportFetchAPI: true, stream: true } },
]);

// Serve files from the app folder only; nothing outside it can be reached through a URL.
function handle(req) {
  const url = new URL(req.url);
  if (url.host !== "app") return new Response("Not found", { status: 404 });
  const file = path.normalize(path.join(APP_DIR, decodeURIComponent(url.pathname)));
  if (!file.startsWith(APP_DIR + path.sep)) return new Response("Not found", { status: 404 });
  return net.fetch(pathToFileURL(file).toString());
}

if (!app.requestSingleInstanceLock()) app.quit();

let win = null;
let fullBounds = null;

function createWindow() {
  win = new BrowserWindow({
    width: 1360,
    height: 880,
    minWidth: 360,
    minHeight: 480,
    title: "VoxLab",
    icon: path.join(APP_DIR, "icon.png"),
    backgroundColor: "#0a0a12",
    autoHideMenuBar: true,
    show: false,
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      backgroundThrottling: false,
    },
  });
  win.once("ready-to-show", () => win.show());
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https:\/\//i.test(url)) shell.openExternal(url);
    return { action: "deny" };
  });
  win.webContents.on("will-navigate", (ev, url) => {
    if (!url.startsWith("voxlab://")) {
      ev.preventDefault();
      if (/^https:\/\//i.test(url)) shell.openExternal(url);
    }
  });
  win.on("closed", () => { win = null; });
  win.loadURL(START);
}

app.on("second-instance", () => {
  if (win) { if (win.isMinimized()) win.restore(); win.focus(); }
});

app.whenReady().then(() => {
  protocol.handle("voxlab", handle);
  Menu.setApplicationMenu(null);
  const ours = (wc) => !!wc && wc.getURL().startsWith("voxlab://");
  session.defaultSession.setPermissionRequestHandler((wc, permission, cb) => {
    cb(ours(wc) && ["media", "speaker-selection", "clipboard-sanitized-write"].includes(permission));
  });
  session.defaultSession.setPermissionCheckHandler((wc, permission) => ours(wc) && ["media", "speaker-selection"].includes(permission));

  ipcMain.handle("hotkeys:set", (_e, list) => {
    globalShortcut.unregisterAll();
    const ok = [];
    const failed = [];
    for (const acc of Array.isArray(list) ? list.slice(0, 200) : []) {
      if (typeof acc !== "string" || acc.length > 40) continue;
      try {
        const done = globalShortcut.register(acc, () => win && win.webContents.send("hotkey", acc));
        (done ? ok : failed).push(acc);
      } catch {
        failed.push(acc);
      }
    }
    return { ok, failed };
  });

  ipcMain.handle("compact:set", (_e, on) => {
    if (!win) return;
    if (on) {
      if (!fullBounds) fullBounds = win.getBounds();
      if (win.isMaximized()) win.unmaximize();
      win.setSize(380, 600);
      win.setAlwaysOnTop(true, "floating");
    } else {
      win.setAlwaysOnTop(false);
      if (fullBounds) win.setBounds(fullBounds);
      fullBounds = null;
    }
  });

  createWindow();
});

app.on("will-quit", () => globalShortcut.unregisterAll());
app.on("window-all-closed", () => app.quit());
