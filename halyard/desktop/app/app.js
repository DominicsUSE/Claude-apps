"use strict";
// Halyard desktop interface. Everything shown comes from the Halyard service;
// nothing here invents a value. Missing data is shown as missing.

const $ = s => document.querySelector(s);
const $$ = s => [...document.querySelectorAll(s)];
const api = async (method, path, body) => {
  const r = await window.halyard.call(method, path, body);
  if (!r.ok) throw new Error(r.error);
  return r.data;
};

let status = null, servers = [], unavailable = [], settings = null;

// Who controls the machine a server runs on, in plain words. The service
// rejects any other value in the signed list.
const HOSTING = {
  home: "Home server", owned: "Operator-owned", colocated: "Colocated",
  rented: "Rented server", "free-tier": "Free cloud tier", community: "Community-hosted",
};
const hostingLabel = o => HOSTING[o] || o || "Unknown hosting";

// How much of a server's description rests on what. Halyard can check a
// signature, not a claim: even a certified location is the operator's
// statement, made with their offline key. Nothing here is "verified" by
// Halyard itself.
const BASIS = {
  operator: ["location: operator's word", "The operator states this location. Halyard cannot check it."],
  provider: ["location: provider's word", "The operator relays the hosting provider's stated location. Halyard cannot check it."],
  independent: ["location: evidence cited", "The operator states this location was checked independently. Halyard cannot confirm that check."],
  unknown: ["location unknown", "The operator does not know where this machine is."],
};
function trustInfo(s) {
  const t = s.trust;
  if (!t || !t.certified) {
    return { tag: "uncertified", title: "No root certificate is pinned for this network: every detail shown is as listed by the control plane, which could change it.", basis: "Not certified: as listed by the control plane" };
  }
  const [tag, title] = BASIS[t.locationBasis] || BASIS.unknown;
  const ev = t.locationEvidence ? ` Evidence cited: ${t.locationEvidence}.` : "";
  return { tag, title: `${title}${ev} Certificate ${t.serial} from root ${t.root}, valid until ${new Date(t.expires * 1000).toLocaleDateString()}.`,
    basis: `${tag[0].toUpperCase()}${tag.slice(1)}${ev ? ` (${t.locationEvidence})` : ""}; certified by the operator's offline root key` };
}
let locFilter = "all", locDisplay = "list";
const open = new Set();

function el(tag, attrs = {}, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (k === "class") e.className = v;
    else if (k.startsWith("on")) e.addEventListener(k.slice(2), v);
    else if (v === true) e.setAttribute(k, "");
    else if (v !== false && v != null) e.setAttribute(k, v);
  }
  for (const k of kids.flat()) if (k != null) e.append(k instanceof Node ? k : document.createTextNode(String(k)));
  return e;
}

let toastTimer;
function toast(msg) {
  const t = $("#toast");
  t.textContent = msg; t.hidden = false;
  clearTimeout(toastTimer); toastTimer = setTimeout(() => (t.hidden = true), 4500);
}

async function act(btn, fn) {
  if (btn) btn.disabled = true;
  try { return await fn(); } catch (e) { toast(e.message); } finally { if (btn) btn.disabled = false; }
}

// ---------- navigation ----------
function show(view) {
  $$(".view").forEach(v => (v.hidden = v.id !== "view-" + view));
  $$(".nav-item").forEach(b => b.toggleAttribute("aria-current", b.dataset.view === view) || b.removeAttribute("aria-current"));
  $$(".nav-item").forEach(b => { if (b.dataset.view === view) b.setAttribute("aria-current", "page"); });
  if (view === "locations") loadServers();
  if (view === "settings") renderAccount();
  if (view === "speed") loadSpeed();
  $(".main").scrollTop = 0;
}
$$(".nav-item").forEach(b => b.addEventListener("click", () => show(b.dataset.view)));
document.addEventListener("click", e => { const g = e.target.closest("[data-goto]"); if (g) show(g.dataset.goto); });

// ---------- formatting ----------
const fmtBytes = n => {
  if (!n) return "0 B";
  const u = ["B", "KB", "MB", "GB", "TB"]; let i = 0;
  while (n >= 1000 && i < u.length - 1) { n /= 1000; i++; }
  return `${n.toFixed(n < 10 && i ? 1 : 0)} ${u[i]}`;
};
const fmtDur = ms => {
  const s = Math.max(0, Math.floor(ms / 1000));
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60;
  return `${h}:${String(m).padStart(2, "0")}:${String(r).padStart(2, "0")}`;
};
const flag = cc => el("img", { class: "flag", src: `flags/${cc.toLowerCase()}.svg`, alt: "" });
const STATE = {
  unknown: ["Status unknown", "warn"],
  connected: ["Connected", "ok"], connecting: ["Connecting", "busy"], reconnecting: ["Reconnecting", "busy"],
  disconnected: ["Disconnected", ""], blocked: ["Blocking traffic", "warn"], error: ["Not connected", "warn"],
};

// ---------- home ----------
let rateSample = null;
function renderStatus() {
  const s = status;
  if (!s) return;
  const [label, tone] = STATE[s.state] || [s.state, ""];
  $("#mast").dataset.state = s.state;
  const st = $("#h-state"); st.textContent = label; st.className = "state " + tone;
  $("#nav-state").replaceChildren(el("span", { class: "dot " + tone }), label);

  const btn = $("#h-connect");
  const busy = s.state === "connecting" || s.state === "reconnecting";
  if (s.state === "connected" || busy) { btn.textContent = busy ? "Cancel" : "Disconnect"; btn.classList.add("connected"); btn.classList.remove("primary"); }
  else { btn.textContent = s.state === "blocked" ? "Try again" : "Quick connect"; btn.classList.remove("connected"); btn.classList.add("primary"); }

  if (s.server) {
    $("#h-place").textContent = `${s.server.city}, ${s.server.countryName}`;
    const via = s.entry ? `Multihop: enters through ${s.entry.city}, ${s.entry.countryName}, leaves through ${s.server.city}.` : "";
    $("#h-sub").textContent = {
      connected: via || "Your traffic is encrypted and leaves the internet from this server.",
      connecting: "Connecting and waiting for the server to answer.",
      reconnecting: "Re-establishing the tunnel. Traffic is held until it is back.",
    }[s.state] || "Last used location.";
  } else if (s.profile === "custom" && s.state === "connected") {
    $("#h-place").textContent = "Your own server";
    $("#h-sub").textContent = "Connected to the WireGuard server you imported.";
  } else if (s.state === "unknown") {
    $("#h-place").textContent = "Status unknown";
    $("#h-sub").textContent = s.error || "The Halyard service is not answering, so this app cannot tell whether your traffic is protected.";
  } else if (s.state === "blocked") {
    $("#h-place").textContent = "Traffic is blocked";
    $("#h-sub").textContent = (s.error ? s.error + ". " : "") + "The kill switch keeps your traffic from leaving outside the VPN. Connect, or change the kill switch in Settings.";
  } else if (s.state === "error") {
    $("#h-place").textContent = "Not protected";
    $("#h-sub").textContent = s.error || "The connection failed.";
  } else if (busy) {
    $("#h-place").textContent = "Finding the best server";
    $("#h-sub").textContent = "Measuring and connecting.";
  } else {
    $("#h-place").textContent = s.protections && s.protections.blocking ? "Traffic is blocked" : "Not protected";
    $("#h-sub").textContent = s.protections && s.protections.blocking
      ? "Kill switch is set to always. Connect to use the internet."
      : "Your traffic goes directly through your internet provider.";
  }
  const warn = $("#h-warn");
  warn.textContent = (s.warnings || []).join(" ");
  warn.hidden = !warn.textContent;
  const unknown = s.state === "unknown";
  if (unknown) {
    $("#h-target").textContent = "";
  } else if (!s.account && !s.hasCustomConfig) {
    $("#h-target").textContent = "Log in or create an account in Settings, or import your own WireGuard server, to connect.";
  } else $("#h-target").textContent = "";

  const conn = s.state === "connected";
  let rate = "";
  if (conn && s.stats) {
    const now = Date.now();
    if (rateSample && now > rateSample.t) {
      const dt = (now - rateSample.t) / 1000;
      const down = Math.max(0, (s.stats.rxBytes - rateSample.rx) / dt), up = Math.max(0, (s.stats.txBytes - rateSample.tx) / dt);
      rate = `${fmtBytes(down)}/s down, ${fmtBytes(up)}/s up`;
    }
    rateSample = { t: now, rx: s.stats.rxBytes, tx: s.stats.txBytes };
  } else rateSample = null;

  const facts = [
    ["Protocol", s.protocol || "WireGuard"],
    ["Server", s.server ? `${s.server.id}${s.server.virtual ? " (virtual location)" : ""}` : conn && s.profile === "custom" ? "Imported config" : "None"],
    ["Duration", conn && s.connectedAt ? el("span", { id: "dur", "data-since": s.connectedAt }, fmtDur(Date.now() - Date.parse(s.connectedAt))) : "None"],
    ["Latency", s.server && s.server.latencyMs >= 0 ? `${s.server.latencyMs} ms (measured before connecting)` : "Not measured"],
    ["Exit address", s.expectedExitIP || "None"],
    ["Transferred", conn ? `${fmtBytes(s.stats.rxBytes)} received, ${fmtBytes(s.stats.txBytes)} sent` : "None"],
    ["Current rate", rate || "None"],
    ["Server load", s.server ? `${s.server.load}%` : "None"],
    ["Stability", conn ? (s.handshakeAgeSec < 150 ? `Healthy (key exchanged ${Math.round(s.handshakeAgeSec)} s ago)` : "Checking") : "None"],
  ];
  $("#h-facts").replaceChildren(...facts.flatMap(([k, v]) => [el("dt", {}, k), el("dd", {}, v)]));

  const p = s.protections || {};
  const ks = settings ? settings.killSwitch : "on";
  // With the service unverified or unreachable, nothing is known about the
  // protections: show that, not settings cached from an earlier answer.
  const prot = unknown ? [["Protections", ["Unknown: the service did not answer or could not be verified", "warn"]]] : [
    ["Encryption", conn ? ["ChaCha20-Poly1305", "good"] : ["Off", ""]],
    ["Kill switch", p.killSwitch ? ["Active", "good"] : p.blocking ? ["Blocking traffic", "warn"] : [ks === "off" ? "Off" : `${ks === "always" ? "Always" : "On"}, ready`, ks === "off" ? "warn" : ""]],
    ["DNS", p.dnsProtected ? [`Through the tunnel (${(s.dns || [])[0] || ""})`, "good"] : ["Your provider's resolver", conn ? "warn" : ""]],
    ["IPv6", p.ipv6Protected ? ["Protected", "good"] : ["Not protected", conn ? "warn" : ""]],
    ["DNS filtering", [settings ? ["Off", "Ads and trackers", "Ads, trackers and malware"][settings.dnsBlocking] : "", ""]],
  ];
  $("#h-prot").replaceChildren(...prot.flatMap(([k, [v, c]]) => [el("dt", {}, k), el("dd", { class: c }, v)]));
  renderSecurity();
  renderAbout();
  if (!$("#view-locations").hidden) renderLocations();
}
setInterval(() => { const d = $("#dur"); if (d) d.textContent = fmtDur(Date.now() - Date.parse(d.dataset.since)); }, 1000);

$("#h-connect").addEventListener("click", e => act(e.currentTarget, async () => {
  const s = status && status.state;
  if (s === "connected" || s === "connecting" || s === "reconnecting") return api("POST", "/v1/disconnect");
  if (!status.account && status.hasCustomConfig) return api("POST", "/v1/connect", { target: "", custom: true });
  return api("POST", "/v1/connect", { target: "", custom: false });
}));

// ---------- locations ----------
async function loadServers(refresh) {
  try {
    if (refresh || !servers.length) await api("POST", "/v1/servers/refresh").catch(() => {});
    servers = await api("GET", "/v1/servers");
    unavailable = await api("GET", "/v1/locations/unavailable").catch(() => []);
  } catch (e) { toast(e.message); }
  renderLocations();
}

function loadBar(load) {
  const cls = load >= 80 ? "high" : load >= 50 ? "mid" : "";
  return el("span", { class: "load", title: `Server load ${load}%` }, el("i", {}, el("b", { class: cls, style: `width:${Math.max(3, load)}%` })), `${load}%`);
}
const latText = ms => (ms >= 0 ? `${ms} ms` : "-");

function isFav(key) { return settings && settings.favorites.includes(key); }
async function toggleFav(key) {
  const fav = new Set(settings.favorites);
  fav.has(key) ? fav.delete(key) : fav.add(key);
  await saveSettings({ ...settings, favorites: [...fav] });
  renderLocations();
}
const connectTo = target => act(null, async () => { show("home"); await api("POST", "/v1/connect", { target, custom: false }); });

function renderLocations() {
  const q = $("#loc-search").value.trim().toLowerCase();
  const sort = $("#loc-sort").value;
  const recent = settings ? settings.recents : [];
  const byCountry = new Map();
  for (const s of servers) {
    if (q && !`${s.countryName} ${s.city} ${s.country} ${s.id}`.toLowerCase().includes(q)) continue;
    if (locFilter === "fav" && !(isFav(s.id) || isFav(s.country))) continue;
    if (locFilter === "recent" && !recent.includes(s.id)) continue;
    if (!byCountry.has(s.country)) byCountry.set(s.country, []);
    byCountry.get(s.country).push(s);
  }
  const best = list => list.filter(s => s.latencyMs >= 0).reduce((m, s) => Math.min(m, s.latencyMs), Infinity);
  const minLoad = list => Math.min(...list.map(s => s.load));
  let groups = [...byCountry.entries()];
  groups.sort((a, b) => sort === "latency" ? best(a[1]) - best(b[1]) : sort === "load" ? minLoad(a[1]) - minLoad(b[1]) : a[1][0].countryName.localeCompare(b[1][0].countryName));

  const list = $("#loc-list");
  if (!servers.length) {
    list.replaceChildren(el("li", { class: "empty" }, status && status.account ? "No servers are online right now. Locations appear here as soon as a server reports in." : "Log in to load the server list. Settings, Account."));
  } else if (!groups.length) {
    list.replaceChildren(el("li", { class: "empty" }, locFilter === "fav" ? "No favourites yet. Use the star next to a country or server." : locFilter === "recent" ? "No recent connections." : `Nothing matches "${q}".`));
  } else {
    const current = status && status.server && status.server.id;
    list.replaceChildren(...groups.map(([cc, ss]) => {
      const cities = [...new Set(ss.map(s => s.city))];
      const b = best(ss);
      const li = el("li", { class: "country" + (open.has(cc) ? " open" : "") });
      const main = el("div", { class: "row-main", role: "button", tabindex: "0", "aria-expanded": String(open.has(cc)),
        title: `Connect to the best server in ${ss[0].countryName}`,
        onclick: e => { if (!e.target.closest(".chev,.star")) connectTo(cc); },
        onkeydown: e => { if (e.key === "Enter") connectTo(cc); } },
        el("button", { class: "chev", "aria-label": `Show servers in ${ss[0].countryName}`, onclick: () => { open.has(cc) ? open.delete(cc) : open.add(cc); renderLocations(); } }, "›"),
        flag(cc),
        el("span", { class: "cname" }, ss[0].countryName, ss.some(s => s.virtual) && ss.every(s => s.virtual) ? el("span", { class: "tag virtual" }, "virtual") : null,
          el("small", {}, `${cities.join(", ")}, ${ss.length} server${ss.length > 1 ? "s" : ""}`)),
        el("span", { class: "num lat-col" }, Number.isFinite(b) ? `${b} ms` : "-"),
        loadBar(minLoad(ss)),
        el("span", { class: "num" }, ss.some(s => s.id === current) ? "Connected" : ""),
        el("button", { class: "star", "aria-label": `Favourite ${ss[0].countryName}`, "aria-pressed": String(isFav(cc)), onclick: () => toggleFav(cc) }, isFav(cc) ? "★" : "☆"));
      li.append(main);
      if (open.has(cc)) {
        li.append(el("ul", { class: "servers" }, ss.sort((a, b) => a.city.localeCompare(b.city) || a.id.localeCompare(b.id)).map(s =>
          el("li", {},
            el("span", {}, s.city, " ", el("span", { class: "sid" }, s.id),
              s.virtual ? el("span", { class: "tag virtual", title: `This server is physically in ${s.physicalCountry}` }, `virtual, in ${s.physicalCountry}`) : null,
              el("span", { class: "tag", title: `Hosting provider, as declared: ${s.provider}` }, hostingLabel(s.ownership)),
              el("span", { class: "tag basis", title: trustInfo(s).title }, trustInfo(s).tag)),
            el("span", { class: "num" }, latText(s.latencyMs)),
            loadBar(s.load),
            el("button", { class: "btn small", onclick: () => connectTo(s.id) }, s.id === current ? "Connected" : "Connect"),
            el("button", { class: "star", "aria-label": `Favourite ${s.id}`, "aria-pressed": String(isFav(s.id)), onclick: () => toggleFav(s.id) }, isFav(s.id) ? "★" : "☆")))));
      }
      return li;
    }));
  }

  // Recommended: the three best by measured latency and load, as the service ranks them.
  const measured = servers.filter(s => s.latencyMs >= 0 && s.load < 95)
    .sort((a, b) => a.latencyMs * (1 + 2 * (a.load / 100) ** 2) - b.latencyMs * (1 + 2 * (b.load / 100) ** 2)).slice(0, 3);
  $("#loc-recommended").replaceChildren(...(measured.length
    ? [el("span", { class: "label" }, "Best for you now"), ...measured.map(s => el("button", { class: "btn small", onclick: () => connectTo(s.id) }, flag(s.country), ` ${s.city} ${s.latencyMs} ms`))]
    : servers.length ? [el("span", { class: "label" }, "Measure latency to see which servers are fastest from here.")] : []));

  const countries = new Set(servers.map(s => s.country)).size;
  const virt = servers.filter(s => s.virtual).length;
  $("#loc-note").textContent = servers.length
    ? `${servers.length} servers online in ${countries} countries. ${virt ? `${virt} virtual location${virt > 1 ? "s are" : " is"} hosted in another country and marked as such. ` : "No location is marked virtual. "}Locations, providers and hosting types are the operator's statements; each row says what backs them. Latency is measured from this computer; load is reported by each server.`
    : "";
  renderUnavailable();
  if (locDisplay === "map") renderMap();
}

// Planned and offline locations: shown so the list is honest about what
// exists, never connectable and never counted as online.
function renderUnavailable() {
  const box = $("#loc-unavailable");
  const items = unavailable.slice().sort((a, b) => a.countryName.localeCompare(b.countryName) || a.city.localeCompare(b.city));
  box.hidden = !items.length;
  $("#loc-unavailable-list").replaceChildren(...items.map(l =>
    el("li", {}, flag(l.country),
      el("span", { class: "cname" }, l.countryName, el("small", {}, [l.city, l.note].filter(Boolean).join(". "))),
      el("span", { class: "tag" + (l.status === "planned" ? " planned" : "") }, l.status === "planned" ? "Planned, no server yet" : "Offline"),
      l.ownership ? el("span", { class: "tag" }, hostingLabel(l.ownership)) : null)));
}

const landPath = window.WORLD_LAND || "";
function renderMap() {
  const box = $("#loc-map");
  const W = 960, H = 480;
  const proj = (lat, lon) => [(lon + 180) / 360 * W, (90 - lat) / 180 * H];
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", `0 40 ${W} 380`);
  svg.setAttribute("role", "img");
  svg.setAttribute("aria-label", "Map of server locations");
  const land = document.createElementNS(ns, "path");
  land.setAttribute("d", landPath); land.setAttribute("class", "land");
  svg.append(land);
  const current = status && status.server && status.server.id;
  for (const s of servers) {
    if (!s.lat && !s.lon) continue;
    const [x, y] = proj(s.lat, s.lon);
    const c = document.createElementNS(ns, "circle");
    c.setAttribute("cx", x); c.setAttribute("cy", y); c.setAttribute("r", 5);
    c.setAttribute("class", "srv" + (s.id === current ? " active" : ""));
    c.setAttribute("tabindex", "0");
    const t = document.createElementNS(ns, "title");
    t.textContent = `${s.city}, ${s.countryName}${s.virtual ? " (virtual)" : ""}: load ${s.load}%${s.latencyMs >= 0 ? `, ${s.latencyMs} ms` : ""}. Click to connect.`;
    c.append(t);
    c.addEventListener("click", () => connectTo(s.id));
    c.addEventListener("keydown", e => { if (e.key === "Enter") connectTo(s.id); });
    svg.append(c);
  }
  box.replaceChildren(svg);
}

$("#loc-search").addEventListener("input", renderLocations);
$("#loc-sort").addEventListener("change", renderLocations);
$$("[data-filter]").forEach(b => b.addEventListener("click", () => {
  locFilter = b.dataset.filter;
  $$("[data-filter]").forEach(x => x.setAttribute("aria-selected", String(x === b)));
  renderLocations();
}));
$$("[data-display]").forEach(b => b.addEventListener("click", () => {
  locDisplay = b.dataset.display;
  $$("[data-display]").forEach(x => x.setAttribute("aria-pressed", String(x === b)));
  $("#loc-map").hidden = locDisplay !== "map";
  renderLocations();
}));
$("#loc-probe").addEventListener("click", e => act(e.currentTarget, async () => {
  e.currentTarget.textContent = "Measuring";
  try { servers = await api("POST", "/v1/servers/probe"); renderLocations(); }
  finally { e.currentTarget.textContent = "Measure latency"; }
}));

// ---------- security ----------
function renderSecurity() {
  const s = status;
  if (!s) return;
  const p = s.protections || {};
  const yes = (on, t = "Active", f = "Not active") => el("span", { class: on ? "good" : "" }, on ? t : f);
  const rows = [
    ["VPN", STATE[s.state] ? STATE[s.state][0] : s.state],
    ["Kill switch", p.killSwitch ? yes(true) : p.blocking ? el("span", { class: "warn" }, "Blocking all traffic") : settings ? `Set to ${settings.killSwitch}` : ""],
    ["DNS leak protection", yes(p.dnsProtected)],
    ["IPv6 leak protection", yes(p.ipv6Protected)],
    ["Protocol", "WireGuard"],
    ["Location", s.server ? `${s.server.city}, ${s.server.countryName}${s.server.virtual ? `, virtual (hosted in ${s.server.physicalCountry})` : ""}` : s.profile === "custom" ? "Your own server" : "None"],
    ["Location basis", s.server ? trustInfo(s.server).basis : "None"],
    ["Hosting provider", s.server ? `${s.server.provider} (${hostingLabel(s.server.ownership)}), as declared by the operator` : "None"],
    ["Server storage", s.server ? (s.server.diskless ? "RAM-only, as declared by the operator (not verified)" : "Uses a disk, as declared by the operator; traffic logging is configured off") : "None"],
    ["Encrypted", yes(s.state === "connected", "Yes, ChaCha20-Poly1305", "No")],
    ["Diagnostics", settings && settings.diagnostics ? "On: last 200 log lines kept in memory on this computer, never sent" : "Off: nothing is collected"],
    ["Analytics and telemetry", "None built in"],
  ];
  $("#sec-now").replaceChildren(...rows.flatMap(([k, v]) => [el("dt", {}, k), el("dd", {}, v)]));
  $("#sec-key").replaceChildren(
    el("dt", {}, "Public key"), el("dd", { class: "mono" }, s.devicePublicKey || "No key yet (created when you log in)"),
    el("dt", {}, "Last rotated"), el("dd", {}, s.keyRotatedAt ? new Date(s.keyRotatedAt).toLocaleString() : "Never"),
    el("dt", {}, "Private key"), el("dd", {}, "Stored by the Halyard service, encrypted with Windows DPAPI. This app never sees it."));
  $("#sec-rotate").disabled = !s.account;
}
$("#sec-run").addEventListener("click", e => act(e.currentTarget, async () => {
  $("#sec-results").replaceChildren(el("li", {}, el("span", { class: "res info" }, "Running"), "Contacting the test services"));
  const r = await window.halyard.leakTest();
  $("#sec-results").replaceChildren(...r.results.map(x => el("li", {},
    el("span", { class: "res " + (x.pass === true ? "pass" : x.pass === false ? "fail" : "info") }, x.pass === true ? "Pass" : x.pass === false ? "Leak" : "Info"),
    el("span", {}, el("b", {}, x.check), el("br"), x.detail))));
  if (!r.connected) toast("Connect first to check that the VPN protects you. Results while disconnected show your normal connection.");
}));
$("#sec-rotate").addEventListener("click", e => act(e.currentTarget, async () => { await api("POST", "/v1/keys/rotate"); toast("New key created and registered. Connections now use it."); }));

// ---------- speed ----------
const SPEED_NAMES = { "vpn:connected": "VPN server, through the tunnel", "cloudflare:direct": "Cloudflare, without VPN", "cloudflare:connected": "Cloudflare, through the VPN" };
async function loadSpeed() {
  try { renderSpeed(await api("GET", "/v1/speedtest")); } catch (e) { toast(e.message); }
}
function renderSpeed(results) {
  const keys = Object.keys(results);
  $("#sp-table").hidden = !keys.length;
  const ms = l => (l && l.received ? `${l.medianMs} ms` : "-");
  $("#sp-table tbody").replaceChildren(...keys.map(k => {
    const r = results[k];
    return el("tr", {}, el("td", {}, SPEED_NAMES[k] || k, r.server ? el("div", { class: "hint" }, r.server) : null, r.errors ? el("div", { class: "hint" }, r.errors.join("; ")) : null),
      el("td", {}, r.download.mbps ? `${r.download.mbps} Mbit/s` : "-"), el("td", {}, r.upload.mbps ? `${r.upload.mbps} Mbit/s` : "-"),
      el("td", {}, ms(r.latency)), el("td", {}, r.latency && r.latency.received > 1 ? `${r.latency.jitterMs} ms` : "-"),
      el("td", {}, r.latency && r.latency.sent ? `${r.latency.lossPct}%` : "-"));
  }));
}
async function runSpeed(btn, target) {
  await act(btn, async () => {
    $$("#view-speed .btn").forEach(b => (b.disabled = true));
    const bar = $("#sp-progress"); bar.hidden = false; bar.classList.remove("run"); void bar.offsetWidth; bar.classList.add("run");
    try { await api("POST", "/v1/speedtest", { Target: target }); await loadSpeed(); }
    finally { bar.hidden = true; $$("#view-speed .btn").forEach(b => (b.disabled = false)); }
  });
}
$("#sp-vpn").addEventListener("click", e => runSpeed(e.currentTarget, "vpn"));
$("#sp-cf").addEventListener("click", e => runSpeed(e.currentTarget, "cloudflare"));

// ---------- settings ----------
async function saveSettings(next) {
  settings = await api("PUT", "/v1/settings", next);
  window.halyard.settingsChanged(settings);
  window.halyard.setTheme(settings.theme);
  fillSettings(); renderStatus();
}
function fillSettings() {
  const f = $("#settings");
  for (const [k, v] of Object.entries(settings)) {
    const inputs = f.querySelectorAll(`[name="${k}"]`);
    inputs.forEach(i => {
      if (i.type === "checkbox") i.checked = !!v;
      else if (i.type === "radio") i.checked = String(v) === i.value;
      else if (i.tagName === "TEXTAREA") i.value = (v || []).join("\n");
      else if (document.activeElement !== i) i.value = v;
    });
  }
  $("#trust-count").textContent = settings.trustedNetworks.length ? `${settings.trustedNetworks.length} trusted network${settings.trustedNetworks.length > 1 ? "s" : ""}` : "No trusted networks";
  const sel = $("#mh-entry"), cur = settings.multihopEntry;
  sel.replaceChildren(el("option", { value: "" }, "Automatic (different country from the exit)"),
    ...servers.map(s => el("option", { value: s.id, selected: s.id === cur }, `${s.city}, ${s.countryName} (${s.id})`)));
  if (cur && !servers.some(s => s.id === cur)) sel.append(el("option", { value: cur, selected: true }, cur));
}
$("#settings").addEventListener("change", e => act(null, async () => {
  const f = e.currentTarget;
  const next = { ...settings };
  for (const i of f.elements) {
    if (!i.name) continue;
    if (i.type === "checkbox") next[i.name] = i.checked;
    else if (i.type === "radio") { if (i.checked) next[i.name] = i.name === "dnsBlocking" ? Number(i.value) : i.value; }
    else if (i.type === "number") next[i.name] = Number(i.value);
    else if (i.tagName === "TEXTAREA") next[i.name] = i.value.split(/\s+/).filter(Boolean);
    else next[i.name] = i.value;
  }
  if (next.killSwitch === "always" && settings.killSwitch !== "always" &&
      !confirm("With the kill switch on Always, you will have no internet access whenever Halyard is not connected, including after closing the app, until you change this setting. Continue?")) {
    fillSettings(); return;
  }
  if (next.multihop && !settings.multihop) toast("Multihop routes through two servers. Expect higher latency and lower speed.");
  await saveSettings(next);
  toast("Settings saved");
}));
$("#trust-net").addEventListener("click", e => act(e.currentTarget, async () => { const r = await api("POST", "/v1/networks/trust", { Trust: true }); settings = await api("GET", "/v1/settings"); fillSettings(); toast(`"${r.network}" is now trusted`); }));
$("#untrust-net").addEventListener("click", e => act(e.currentTarget, async () => { const r = await api("POST", "/v1/networks/trust", { Trust: false }); settings = await api("GET", "/v1/settings"); fillSettings(); toast(`"${r.network}" is no longer trusted`); }));

async function renderAccount() {
  const box = $("#acct");
  if (!status) return;
  if (!status.account) {
    const input = el("input", { type: "text", inputmode: "numeric", placeholder: "16-digit account number", "aria-label": "Account number", maxlength: "19", autocomplete: "off" });
    box.replaceChildren(
      el("p", { class: "hint" }, "Accounts are a random number. No email, name or password."),
      el("div", { class: "row" }, input,
        el("button", { type: "button", class: "btn primary small", onclick: e => act(e.currentTarget, async () => { await api("POST", "/v1/account/login", { Account: input.value }); toast("Logged in. This device has its own key now."); renderAccount(); loadServers(true); }) }, "Log in"),
        el("button", { type: "button", class: "btn small", onclick: e => act(e.currentTarget, async () => {
          const r = await api("POST", "/v1/account/create");
          box.prepend(el("div", { class: "banner" }, "Your account number. Write it down: it is the only way to log in on another device, and Halyard cannot recover it.", el("div", { class: "account-number" }, r.account.replace(/(\d{4})(?=\d)/g, "$1 "))));
          loadServers(true);
        }) }, "Create account")));
    return;
  }
  box.replaceChildren(el("p", { class: "hint" }, "Loading devices"));
  try {
    const devs = await api("GET", "/v1/devices");
    box.replaceChildren(
      el("table", { class: "table" }, el("thead", {}, el("tr", {}, el("th", {}, "Device key"), el("th", {}, "Added"), el("th", {}, ""))),
        el("tbody", {}, devs.map(d => el("tr", {}, el("td", { class: "mono" }, d.publicKey.slice(0, 12) + "…", d.thisDevice ? el("span", { class: "tag" }, "this device") : null),
          el("td", {}, d.created),
          el("td", {}, el("button", { type: "button", class: "btn small danger", onclick: e => act(e.currentTarget, async () => {
            if (!confirm(d.thisDevice ? "Log out and remove this device from the account?" : "Revoke this device? It will no longer be able to connect.")) return;
            await api("POST", "/v1/devices/revoke", { PublicKey: d.publicKey }); renderAccount();
          }) }, d.thisDevice ? "Log out" : "Revoke")))))),
      el("p", { class: "hint" }, "Each device has its own WireGuard key. Revoke any device you no longer use or do not recognise."));
  } catch (e) { box.replaceChildren(el("p", { class: "hint" }, e.message)); }
}

// The file is chosen and read in the app's main process; on Windows the
// import runs elevated (Windows asks for administrator approval), because a
// custom configuration redirects the whole machine's traffic.
$("#conf-import").addEventListener("click", e => act(e.currentTarget, async () => {
  const r = await window.halyard.importConfig();
  if (r.canceled) return;
  if (!r.ok) throw new Error(r.error);
  toast("Configuration imported. Its private key is now stored by the Halyard service.");
}));
$("#conf-connect").addEventListener("click", e => act(e.currentTarget, async () => { show("home"); await api("POST", "/v1/connect", { target: "", custom: true }); }));
$("#conf-remove").addEventListener("click", e => act(e.currentTarget, async () => { await api("DELETE", "/v1/custom"); toast("Imported configuration removed"); }));

// ---------- help & about ----------
$("#diag-load").addEventListener("click", e => act(e.currentTarget, async () => {
  const d = await api("GET", "/v1/diagnostics");
  $("#diag").textContent = JSON.stringify(d, null, 2); $("#diag").hidden = false; $("#diag-copy").hidden = false;
}));
$("#diag-copy").addEventListener("click", () => { navigator.clipboard.writeText($("#diag").textContent); toast("Copied"); });
function renderAbout() {
  $("#about-facts").replaceChildren(
    el("dt", {}, "Service version"), el("dd", {}, status.version),
    el("dt", {}, "Server list"), el("dd", {}, status.serverListUpdated ? `Signed list from ${new Date(status.serverListUpdated).toLocaleString()}` : "Not loaded"));
  $("#conf-connect").hidden = $("#conf-remove").hidden = !status.hasCustomConfig;
}

// ---------- startup ----------
window.halyard.onStatus(s => { status = s; $("#banner").hidden = true; renderStatus(); });
// The service is gone, or something that is not the service answered: show
// no connection state from before, and say which.
window.halyard.onDaemonDown(d => {
  const b = $("#banner");
  b.textContent = d.untrusted ? d.message
    : "The Halyard service is not responding. If you just installed or updated Halyard, wait a few seconds. Otherwise restart Windows or reinstall Halyard.";
  b.hidden = false;
  status = { state: "unknown", error: d.untrusted ? "Not verified: this app could not confirm it is talking to the Halyard service." : "", protections: {} };
  renderStatus();
});
(async () => {
  try {
    settings = await api("GET", "/v1/settings");
    window.halyard.settingsChanged(settings);
    status = await api("GET", "/v1/status");
    servers = await api("GET", "/v1/servers");
    fillSettings(); renderStatus();
  } catch (e) {
    const b = $("#banner"); b.textContent = e.message; b.hidden = false;
  }
})();

$("#recovery-open")?.addEventListener("click", () => window.halyard.openRecoveryGuide());
