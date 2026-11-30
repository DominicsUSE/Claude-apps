// The only bridge between the page and the desktop. Each call is a fixed, named action;
// the page cannot reach Node.js, the file system or arbitrary IPC channels.
const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("voxlab", {
  isDesktop: true,
  setHotkeys: (list) => ipcRenderer.invoke("hotkeys:set", list),
  onHotkey: (fn) => ipcRenderer.on("hotkey", (_e, acc) => fn(acc)),
  setCompact: (opts) => ipcRenderer.invoke("compact:set", opts),
  info: () => ipcRenderer.invoke("app:info"),
  netLog: () => ipcRenderer.invoke("net:log"),
  onNetBlocked: (fn) => ipcRenderer.on("net-blocked", (_e, n) => fn(n)),
  openDataFolder: () => ipcRenderer.invoke("data:open-folder"),
  setPortable: (on) => ipcRenderer.invoke("data:set-portable", !!on),
  clearCache: () => ipcRenderer.invoke("data:clear-cache"),
  wipeAndQuit: () => ipcRenderer.invoke("data:wipe"),
  openLink: (url) => ipcRenderer.invoke("link:open", url),
  native: {
    available: () => ipcRenderer.invoke("native:available"),
    cmd: (cmd, args) => ipcRenderer.invoke("native:cmd", cmd, args),
    onEvent: (fn) => ipcRenderer.on("native-event", (_e, ev) => fn(ev)),
  },
});
