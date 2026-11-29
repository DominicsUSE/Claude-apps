// Small UI toolkit: element builder, icons, form controls, modal, menu and toasts.
export function h(tag, props, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props || {})) {
    if (v == null || v === false) continue;
    if (k === 'class') el.className = v;
    else if (k === 'style' && typeof v === 'object') Object.assign(el.style, v);
    else if (k === 'vars') for (const [n, val] of Object.entries(v)) el.style.setProperty(n, val);
    else if (k.startsWith('on') && typeof v === 'function') el.addEventListener(k.slice(2).toLowerCase(), v);
    else if (k === 'html') el.innerHTML = v;
    else if (['value', 'checked', 'disabled', 'selected', 'min', 'max', 'step', 'multiple', 'accept'].includes(k)) el[k] = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  for (const kid of kids.flat(Infinity)) if (kid != null && kid !== false) el.append(kid.nodeType ? kid : String(kid));
  return el;
}

const P = {
  home: '<path d="M3 11l9-7 9 7v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>',
  mic: '<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/>',
  micOff: '<path d="M15 10V6a3 3 0 0 0-5.7-1.3M9 9v2a3 3 0 0 0 5 2.2M5 11a7 7 0 0 0 11.5 5.3M19 11a7 7 0 0 1-.6 2.8M12 18v3M3 3l18 18"/>',
  grid: '<rect x="3" y="3" width="7" height="7" rx="1.5"/><rect x="14" y="3" width="7" height="7" rx="1.5"/><rect x="3" y="14" width="7" height="7" rx="1.5"/><rect x="14" y="14" width="7" height="7" rx="1.5"/>',
  sparkles: '<path d="M12 3l1.8 4.7L18.5 9.5l-4.7 1.8L12 16l-1.8-4.7L5.5 9.5l4.7-1.8zM19 15l.8 2.2L22 18l-2.2.8L19 21l-.8-2.2L16 18l2.2-.8z"/>',
  library: '<path d="M4 4h4v16H4zM10 4h4v16h-4zM16.5 4.5l3.8 1 -3.6 14.5-3.8-1z"/>',
  rec: '<circle cx="12" cy="12" r="8"/><circle cx="12" cy="12" r="3.5" fill="currentColor"/>',
  sliders: '<path d="M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M20 18h0"/><circle cx="16" cy="6" r="2"/><circle cx="10" cy="12" r="2"/><circle cx="18" cy="18" r="2"/>',
  user: '<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/>',
  chevron: '<path d="M9 6l6 6-6 6"/>',
  activity: '<path d="M3 12h4l3-8 4 16 3-8h4"/>',
  layers: '<path d="M12 3l9 5-9 5-9-5zM3 13l9 5 9-5"/>',
  star: '<path d="M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1L3.2 9.5l6.1-.9z"/>',
  gear: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>',
  wave: '<path d="M2 12h2M6 8v8M10 5v14M14 8v8M18 10v4M22 12h0"/>',
  play: '<path d="M7 4l13 8-13 8z" fill="currentColor"/>',
  pause: '<rect x="6" y="4" width="4" height="16" rx="1" fill="currentColor"/><rect x="14" y="4" width="4" height="16" rx="1" fill="currentColor"/>',
  stop: '<rect x="5" y="5" width="14" height="14" rx="2" fill="currentColor"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  upload: '<path d="M12 16V4M7 9l5-5 5 5M4 20h16"/>',
  download: '<path d="M12 4v12M7 11l5 5 5-5M4 20h16"/>',
  search: '<circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4"/>',
  headphones: '<path d="M4 15v-3a8 8 0 0 1 16 0v3"/><rect x="3" y="14" width="5" height="7" rx="2"/><rect x="16" y="14" width="5" height="7" rx="2"/>',
  shuffle: '<path d="M16 4h4v4M4 20L20 4M20 16v4h-4M15 15l5 5M4 4l5 5"/>',
  edit: '<path d="M4 20h4L19 9l-4-4L4 16zM14 6l4 4"/>',
  trash: '<path d="M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3"/>',
  copy: '<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V5a1 1 0 0 0-1-1H5a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h3"/>',
  x: '<path d="M6 6l12 12M18 6L6 18"/>',
  minimize: '<path d="M4 14h6v6M20 10h-6V4M14 10l7-7M3 21l7-7"/>',
  maximize: '<path d="M15 3h6v6M9 21H3v-6M21 3l-7 7M3 21l7-7"/>',
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>',
  moon: '<path d="M20 14.5A8 8 0 0 1 9.5 4 8 8 0 1 0 20 14.5z"/>',
  link: '<path d="M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1"/>',
  check: '<path d="M5 12l5 5 9-10"/>',
  restart: '<path d="M4 4v6h6M20 12a8 8 0 1 1-2.3-5.7L20 9"/>',
  list: '<path d="M8 6h13M8 12h13M8 18h13M3 6h0M3 12h0M3 18h0"/>',
  folder: '<path d="M3 6a1 1 0 0 1 1-1h5l2 2h9a1 1 0 0 1 1 1v10a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z"/>',
  bolt: '<path d="M13 2L4 14h7l-1 8 9-12h-7z"/>',
  scissors: '<circle cx="6" cy="6" r="3"/><circle cx="6" cy="18" r="3"/><path d="M8.1 8.1L20 20M8.1 15.9L20 4"/>',
  wrench: '<path d="M14.7 6.3a4 4 0 0 0-5.4 5.4L3 18l3 3 6.3-6.3a4 4 0 0 0 5.4-5.4l-2.5 2.5-2.5-.5-.5-2.5z"/>',
  up: '<path d="M12 19V5M6 11l6-6 6 6"/>',
  down: '<path d="M12 5v14M6 13l6 6 6-6"/>',
  shield: '<path d="M12 3l8 3v6c0 4.5-3.4 8.3-8 9-4.6-.7-8-4.5-8-9V6z"/><path d="M9 12l2 2 4-4"/>',
  lock: '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
  logo: '<path d="M3 12h2M7 7v10M11 4v16M15 8v8M19 10v4M21 12h0" stroke-width="2.4"/>',
};
export function icon(name, cls = '') {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  s.setAttribute('viewBox', '0 0 24 24');
  s.setAttribute('fill', 'none');
  s.setAttribute('stroke', 'currentColor');
  s.setAttribute('stroke-width', '1.8');
  s.setAttribute('stroke-linecap', 'round');
  s.setAttribute('stroke-linejoin', 'round');
  s.setAttribute('aria-hidden', 'true');
  if (cls) s.setAttribute('class', cls);
  s.innerHTML = P[name] || '';
  return s;
}

export function btn(label, onClick, opts = {}) {
  const { icon: ic, kind = '', title, size = '', disabled, attrs = {} } = opts;
  const iconOnly = ic && !label;
  return h('button', {
    type: 'button', class: ['btn', kind, size, iconOnly ? 'icon' : ''].filter(Boolean).join(' '), title: title || (iconOnly ? opts.aria : null),
    'aria-label': iconOnly ? (opts.aria || title) : null, onclick: onClick, disabled, ...attrs,
  }, ic ? icon(ic) : null, label || null);
}

const fill = (input) => { const p = ((input.value - input.min) / (input.max - input.min)) * 100; input.style.setProperty('--fill', p + '%'); };

export function slider({ label, value, min, max, step = 0.01, fmt = (v) => v, onInput, tip }) {
  const out = h('output', {}, fmt(value));
  const input = h('input', { type: 'range', min, max, step, value, 'aria-label': label, title: tip || null });
  fill(input);
  input.addEventListener('input', () => { const v = parseFloat(input.value); out.textContent = fmt(v); fill(input); onInput(v); });
  input.addEventListener('dblclick', () => { if (input.dataset.def != null) { input.value = input.dataset.def; input.dispatchEvent(new Event('input')); } });
  return h('label', { class: 'ctl', title: tip || null }, h('div', { class: 'ctl-top' }, h('span', {}, label), out), input);
}

export function toggle(label, checked, onChange, tip) {
  const b = h('button', { type: 'button', class: 'switch', role: 'switch', 'aria-checked': String(!!checked), title: tip || null },
    h('span', { class: 'track' }), h('span', {}, label));
  b.addEventListener('click', () => { const v = b.getAttribute('aria-checked') !== 'true'; b.setAttribute('aria-checked', String(v)); onChange(v); });
  return b;
}

export function seg(options, value, onChange, label) {
  const wrap = h('div', { class: 'seg', role: 'group', 'aria-label': label });
  for (const [v, text] of options) {
    wrap.append(h('button', { type: 'button', 'aria-pressed': String(v === value), onclick: () => {
      wrap.querySelectorAll('button').forEach((b) => b.setAttribute('aria-pressed', 'false'));
      wrap.querySelector(`[data-v="${v}"]`).setAttribute('aria-pressed', 'true');
      onChange(v);
    }, 'data-v': v }, text));
  }
  return wrap;
}

export function select(label, options, value, onChange, opts = {}) {
  const s = h('select', { 'aria-label': label, onchange: () => onChange(s.value) },
    options.map(([v, text]) => h('option', { value: v, selected: v === value }, text)));
  if (opts.bare) return s;
  return h('label', { class: 'field' }, h('span', {}, label), s);
}

export function field(label, input) { return h('label', { class: 'field' }, h('span', {}, label), input); }

// ---------- modal ----------
// Dialogs stack, so a confirmation can open on top of an edit dialog without closing it.
const stack = [];
export function modal(title, body, actions = [], opts = {}) {
  const d = h('dialog', { class: 'modal' + (opts.wide ? ' wide' : ''), 'aria-label': title });
  const foot = h('div', { class: 'modal-foot' });
  const close = () => { if (d.open) d.close(); };
  for (const a of actions) foot.append(btn(a.label, async () => { const r = await a.onClick?.(); if (r !== false) close(); }, { kind: a.kind, icon: a.icon }));
  d.append(
    h('div', { class: 'modal-head' }, h('h2', {}, title), h('div', { class: 'spacer' }), btn('', close, { icon: 'x', kind: 'ghost', aria: 'Close' })),
    h('div', { class: 'modal-body' }, body),
  );
  if (actions.length) d.append(foot);
  d.addEventListener('close', () => {
    const i = stack.indexOf(d);
    if (i >= 0) stack.splice(i, 1);
    d.remove();
    opts.onClose?.();
  });
  document.body.append(d);
  stack.push(d);
  d.showModal();
  return d;
}
export function closeModal() { const d = stack[stack.length - 1]; if (d?.open) d.close(); }
export const modalOpen = () => stack.length > 0;

export function confirmBox(title, text, okLabel = 'OK', danger = false) {
  return new Promise((resolve) => {
    let ok = false;
    modal(title, h('p', {}, text), [
      { label: 'Cancel', kind: 'ghost' },
      { label: okLabel, kind: danger ? 'danger solid' : 'primary', onClick: () => { ok = true; } },
    ], { onClose: () => resolve(ok) });
  });
}

export function promptBox(title, label, value = '') {
  return new Promise((resolve) => {
    let result = null;
    const input = h('input', { type: 'text', value });
    input.addEventListener('keydown', (e) => { if (e.key === 'Enter') { result = input.value.trim(); closeModal(); } });
    modal(title, field(label, input), [
      { label: 'Cancel', kind: 'ghost' },
      { label: 'Save', kind: 'primary', onClick: () => { result = input.value.trim(); } },
    ], { onClose: () => resolve(result || null) });
    setTimeout(() => { input.focus(); input.select(); }, 30);
  });
}

// ---------- context menu ----------
let menuEl = null;
export function menu(x, y, items) {
  closeMenu();
  menuEl = h('div', { class: 'menu', role: 'menu' });
  for (const it of items) {
    if (it === '-') { menuEl.append(h('div', { class: 'sep' })); continue; }
    menuEl.append(h('button', { type: 'button', role: 'menuitem', class: it.danger ? 'danger' : '', onclick: () => { closeMenu(); it.onClick(); } }, it.icon ? icon(it.icon) : null, it.label));
  }
  document.body.append(menuEl);
  const r = menuEl.getBoundingClientRect();
  menuEl.style.left = Math.min(x, innerWidth - r.width - 8) + 'px';
  menuEl.style.top = Math.min(y, innerHeight - r.height - 8) + 'px';
  menuEl.querySelector('button')?.focus();
  setTimeout(() => document.addEventListener('pointerdown', outside), 0);
  menuEl.addEventListener('keydown', (e) => {
    const bs = [...menuEl.querySelectorAll('button')], i = bs.indexOf(document.activeElement);
    if (e.key === 'Escape') closeMenu();
    if (e.key === 'ArrowDown') { e.preventDefault(); bs[(i + 1) % bs.length].focus(); }
    if (e.key === 'ArrowUp') { e.preventDefault(); bs[(i - 1 + bs.length) % bs.length].focus(); }
  });
}
function outside(e) { if (menuEl && !menuEl.contains(e.target)) closeMenu(); }
export function closeMenu() { if (menuEl) { menuEl.remove(); menuEl = null; document.removeEventListener('pointerdown', outside); } }

// ---------- toasts ----------
export function toast(text, kind = '') {
  let box = document.querySelector('.toasts');
  if (!box) { box = h('div', { class: 'toasts', role: 'status', 'aria-live': 'polite' }); document.body.append(box); }
  const t = h('div', { class: 'toast ' + kind }, text);
  box.append(t);
  setTimeout(() => t.remove(), kind === 'error' ? 6000 : 3200);
}

export const fmtTime = (s) => { s = Math.max(0, s || 0); const m = Math.floor(s / 60); return m + ':' + String(Math.floor(s % 60)).padStart(2, '0'); };
export const fmtDur = (s) => (s < 10 ? s.toFixed(1) + 's' : fmtTime(s));
export const fmtSize = (b) => (b > 1048576 ? (b / 1048576).toFixed(1) + ' MB' : Math.max(1, Math.round(b / 1024)) + ' KB');
export const download = (blob, name) => { const a = h('a', { href: URL.createObjectURL(blob), download: name }); document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(a.href), 10000); };
export function pickFiles(accept, multiple = true) {
  return new Promise((resolve) => {
    const i = h('input', { type: 'file', accept, multiple });
    i.addEventListener('change', () => resolve([...i.files]));
    i.click();
  });
}

// Draw a waveform of an AudioBuffer, with optional trim markers.
export function drawWave(canvas, buf, start = 0, end = null, accent = '#8b5cf6') {
  const dpr = devicePixelRatio || 1, w = canvas.clientWidth || 600, hgt = canvas.clientHeight || 110;
  canvas.width = w * dpr; canvas.height = hgt * dpr;
  const g = canvas.getContext('2d');
  g.scale(dpr, dpr);
  g.clearRect(0, 0, w, hgt);
  if (!buf) return;
  const d = buf.getChannelData(0), step = Math.max(1, Math.floor(d.length / w)), dur = buf.duration;
  end = end ?? dur;
  const x0 = (start / dur) * w, x1 = (end / dur) * w;
  for (let x = 0; x < w; x++) {
    let mn = 1, mx = -1;
    for (let i = x * step; i < (x + 1) * step && i < d.length; i++) { if (d[i] < mn) mn = d[i]; if (d[i] > mx) mx = d[i]; }
    g.fillStyle = x >= x0 && x <= x1 ? accent : 'rgba(150,150,170,0.35)';
    g.fillRect(x, ((1 - mx) * hgt) / 2, 1, Math.max(1, ((mx - mn) * hgt) / 2));
  }
  g.fillStyle = 'rgba(255,255,255,0.9)';
  g.fillRect(x0, 0, 2, hgt); g.fillRect(x1 - 2, 0, 2, hgt);
}
