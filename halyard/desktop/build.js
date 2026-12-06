// Builds the Halyard desktop app.
//   node build.js --page-only   generate app assets (fonts, flags, world map, icon) for `npm start`
//   node build.js               also package the Windows installer (run on Windows; CI does)
// Every asset is bundled: the interface never loads anything from the web.
const fs = require("fs");
const path = require("path");
const ROOT = __dirname;
const APP = path.join(ROOT, "app");

function fonts() {
  const dir = path.join(path.dirname(require.resolve("@fontsource/instrument-sans/package.json")), "files");
  fs.mkdirSync(path.join(APP, "fonts"), { recursive: true });
  let css = "";
  for (const w of [400, 500, 600]) {
    const f = `instrument-sans-latin-${w}-normal.woff2`;
    fs.copyFileSync(path.join(dir, f), path.join(APP, "fonts", f));
    css += `@font-face{font-family:"Instrument Sans";font-style:normal;font-weight:${w};font-display:swap;src:url(fonts/${f}) format("woff2")}\n`;
  }
  fs.writeFileSync(path.join(APP, "fonts.css"), css);
}

function flags() {
  const dir = path.join(path.dirname(require.resolve("flag-icons/package.json")), "flags", "4x3");
  fs.mkdirSync(path.join(APP, "flags"), { recursive: true });
  for (const f of fs.readdirSync(dir)) if (/^[a-z]{2}\.svg$/.test(f)) fs.copyFileSync(path.join(dir, f), path.join(APP, "flags", f));
}

// Land outline from Natural Earth (via world-atlas), projected equirectangular
// into a 960x480 box and baked into one SVG path.
function worldMap() {
  const topo = require("world-atlas/land-110m.json");
  const { feature } = require("topojson-client");
  const land = feature(topo, topo.objects.land);
  const W = 960, H = 480;
  const pt = ([lon, lat]) => `${((lon + 180) / 360 * W).toFixed(1)},${((90 - lat) / 180 * H).toFixed(1)}`;
  let d = "";
  for (const f of land.features) {
    const polys = f.geometry.type === "Polygon" ? [f.geometry.coordinates] : f.geometry.coordinates;
    for (const poly of polys) for (const ring of poly) d += "M" + ring.map(pt).join("L") + "Z";
  }
  fs.writeFileSync(path.join(APP, "world.js"), `window.WORLD_LAND=${JSON.stringify(d)};\n`);
}

function icon() {
  // Rendered from the brand mark by build/make-icon.py when Pillow is present;
  // the committed build/icon.png is used otherwise.
  fs.copyFileSync(path.join(ROOT, "build", "icon.png"), path.join(APP, "icon.png"));
}

(async () => {
  fonts(); flags(); worldMap(); icon();
  if (process.argv.includes("--page-only")) return;
  for (const f of ["halyardd.exe", "halyard.exe", "wireguard.dll"]) {
    if (!fs.existsSync(path.join(ROOT, "resources", f))) throw new Error(`resources/${f} is missing: build the Go service and fetch WireGuardNT first (see README)`);
  }
  const builder = require("electron-builder");
  const files = await builder.build({ projectDir: ROOT, win: [], publish: "never" });
  for (const f of files.filter(f => f.endsWith(".exe"))) console.log(`${f}  ${(fs.statSync(f).size / 1e6).toFixed(0)} MB`);
})().catch(e => { console.error(e); process.exit(1); });
