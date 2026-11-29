// Layout test at common Windows resolutions and display scaling levels (CSS size = pixels / scale).
// For every page and a dialog it checks: no sideways overflow, nothing outside the window,
// no squeezed (zero-width) fields, no buttons spilling out of their panel.
// Run: node test/responsive.cjs [screenshotDir]
const { chromium } = require('playwright');
const path = require('path');
const serve = require('./serve.cjs');
const SIZES = [
  ['1280x720 @100%', 1280, 720, 1], ['1366x768 @100%', 1366, 768, 1], ['1920x1080 @100%', 1920, 1080, 1], ['2560x1440 @100%', 2560, 1440, 1], ['3840x2160 @100%', 3840, 2160, 1],
  ['1920x1080 @125%', 1536, 864, 1.25], ['1920x1080 @150%', 1280, 720, 1.5], ['1920x1080 @200%', 960, 540, 2], ['1366x768 @125%', 1093, 614, 1.25], ['1366x768 @150%', 911, 512, 1.5],
  ['1280x720 @150%', 853, 480, 1.5], ['2560x1440 @125%', 2048, 1152, 1.25], ['3840x2160 @150%', 2560, 1440, 1.5], ['3840x2160 @200%', 1920, 1080, 2],
];
const PAGES = ['home', 'changer', 'studio', 'board', 'library', 'recorder', 'presets', 'profiles', 'privacy', 'settings'];
const shots = process.argv[2];

(async () => {
  const { server, url } = await serve();
  const browser = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream'] });
  const problems = [];
  for (const [name, w, hgt, dpr] of SIZES) {
    const ctx = await browser.newContext({ viewport: { width: w, height: hgt }, deviceScaleFactor: dpr, permissions: ['microphone'] });
    const page = await ctx.newPage();
    await page.goto(url + 'vendor/argon2.LICENSE.txt');
    await page.evaluate(() => localStorage.setItem('voxlab.state.v1', JSON.stringify({ version: 1, onboarded: true })));
    await page.goto(url);
    await page.waitForSelector('.view h1');
    for (const v of PAGES) {
      await page.click(`.nav-item[data-view="${v}"]`);
      await page.waitForTimeout(140);
      const issues = await page.evaluate(() => {
        const out = [], W = innerWidth;
        const vis = (el) => { const r = el.getBoundingClientRect(); const cs = getComputedStyle(el); return r.width > 0 && r.height > 0 && cs.visibility !== 'hidden' && cs.display !== 'none'; };
        const view = document.getElementById('view');
        if (view.scrollWidth > view.clientWidth + 1) out.push(`sideways scroll (${view.scrollWidth} > ${view.clientWidth})`);
        for (const el of document.querySelectorAll('.panel, .btn, .chip, input, select, .card, .pad, .stat, .seg, .page-tab, .nav-item, .topbar > *')) {
          if (!vis(el) || el.closest('.menu, dialog')) continue;
          const r = el.getBoundingClientRect();
          if (r.right > W + 1 || r.left < -1) out.push(`${el.className || el.tagName} outside window (${Math.round(r.left)}..${Math.round(r.right)} of ${W})`);
        }
        for (const el of document.querySelectorAll('input:not([type=checkbox]):not([type=color]):not([type=range]), select')) {
          if (vis(el) && el.getBoundingClientRect().width < 60) out.push(`squeezed field ${el.getAttribute('aria-label') || el.type} (${Math.round(el.getBoundingClientRect().width)} px)`);
        }
        for (const el of document.querySelectorAll('.panel .btn')) {
          if (!vis(el)) continue;
          const p = el.closest('.panel').getBoundingClientRect(), r = el.getBoundingClientRect();
          if (r.right > p.right + 1) out.push(`button "${el.textContent.trim().slice(0, 24)}" spills out of its panel`);
        }
        return [...new Set(out)].slice(0, 8);
      });
      for (const i of issues) problems.push(`${name} · ${v}: ${i}`);
      if (shots && ['1366x768 @100%', '1920x1080 @100%', '1920x1080 @200%'].includes(name)) await page.screenshot({ path: path.join(shots, `${name.replace(/[ @%]/g, '').replace('x', 'x')}-${v}.png`) });
    }
    // a large dialog must fit and scroll inside
    await page.click('.nav-item[data-view="board"]');
    await page.click('.pad >> nth=0', { button: 'right' });
    await page.click('.menu >> text=Edit…');
    await page.waitForSelector('dialog[open] canvas.wave');
    const dlg = await page.evaluate(() => { const d = document.querySelector('dialog[open]').getBoundingClientRect(); const b = document.querySelector('dialog[open] .modal-body'); const f = document.querySelector('dialog[open] .modal-foot').getBoundingClientRect(); return { fits: d.left >= 0 && d.top >= 0 && d.right <= innerWidth && d.bottom <= innerHeight, footVisible: f.bottom <= innerHeight, scrolls: b.scrollHeight <= b.clientHeight || getComputedStyle(b).overflowY === 'auto' }; });
    if (!dlg.fits || !dlg.footVisible || !dlg.scrolls) problems.push(`${name} · dialog: ${JSON.stringify(dlg)}`);
    await ctx.close();
  }
  await browser.close(); server.close();
  require('fs').writeFileSync(path.join(__dirname, 'responsive-result.json'), JSON.stringify({ sizes: SIZES.map((s) => s[0]), pages: PAGES, problems, ranAt: new Date().toISOString() }, null, 2));
  if (problems.length) { console.error('LAYOUT PROBLEMS (' + problems.length + '):\n' + problems.join('\n')); process.exit(1); }
  console.log(`RESPONSIVE OK: ${SIZES.length} sizes x ${PAGES.length} pages + dialog, no layout problems`);
})().catch((e) => { console.error('FAIL:', e.message); process.exit(1); });
