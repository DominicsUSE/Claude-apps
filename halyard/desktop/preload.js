// The only bridge between the page and the app: a fixed set of functions.
const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("halyard", {
  call: (method, path, body) => ipcRenderer.invoke("daemon", method, path, body),
  importConfig: () => ipcRenderer.invoke("import-config"),
  leakTest: () => ipcRenderer.invoke("leaktest"),
  setTheme: t => ipcRenderer.invoke("theme", t),
  settingsChanged: s => ipcRenderer.invoke("settings-changed", s),
  openRecoveryGuide: () => ipcRenderer.invoke("open-recovery-guide"),
  onStatus: cb => ipcRenderer.on("status", (_e, s) => cb(s)),
  onDaemonDown: cb => ipcRenderer.on("daemon-down", (_e, d) => cb({ untrusted: !!(d && d.untrusted), message: String((d && d.message) || "") })),
});
