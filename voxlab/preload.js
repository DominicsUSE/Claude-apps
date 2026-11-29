// The only bridge between the page and the desktop: global hotkeys and quick access mode.
const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("voxlab", {
  isDesktop: true,
  setHotkeys: (list) => ipcRenderer.invoke("hotkeys:set", list),
  onHotkey: (fn) => ipcRenderer.on("hotkey", (_e, acc) => fn(acc)),
  setCompact: (on) => ipcRenderer.invoke("compact:set", !!on),
});
