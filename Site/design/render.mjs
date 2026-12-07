// Renders every mockup in pages/ to renders/<page>-<width>-<light|dark>.png:
// full-page screenshots at 1440 (1x) and 390 (2x) wide, in both colour schemes.
// With --archive the previous renders move to Branding/process/site/<n>/ first; without it they are overwritten.
// Also prints any page that scrolls sideways.
// Usage: node render.mjs [filter] [--archive] [--slices <dir>]   (--slices: also 1000px-tall slices, for close review)
import { readdirSync, statSync, mkdirSync, existsSync, renameSync } from "node:fs";
import { join, relative } from "node:path";
import { launch, design, repo } from "./tools/pw.mjs";

const args = process.argv.slice(2);
const sl = args.indexOf("--slices"); const slices = sl >= 0 ? args.splice(sl, 2)[1] : null;
const ar = args.indexOf("--archive"); const archive = ar >= 0 && args.splice(ar, 1).length > 0;
const filter = args[0] ?? "";
const walk = d => readdirSync(d).flatMap(f => { const p = join(d, f); return statSync(p).isDirectory() ? walk(p) : [p]; });
const pages = walk(join(design, "pages")).filter(p => p.endsWith(".html") && relative(design, p).includes(filter));
const out = join(design, "renders");
mkdirSync(out, { recursive: true });

const old = readdirSync(out).filter(f => f.endsWith(".png") && f.includes(filter));
if (archive && old.length) {
  const base = join(repo, "Branding/process/site"); mkdirSync(base, { recursive: true });
  let n = 1; while (existsSync(join(base, String(n)))) n++;
  mkdirSync(join(base, String(n)));
  for (const f of old) renameSync(join(out, f), join(base, String(n), f));
  console.log(`kept ${old.length} earlier renders in Branding/process/site/${n}/`);
}

const browser = await launch();
for (const p of pages) {
  const name = relative(join(design, "pages"), p).replace(/\.html$/, "").replace(/\//g, "-");
  for (const [width, scale] of [[1440, 1], [390, 2]]) for (const scheme of ["light", "dark"]) {
    const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: scale, colorScheme: scheme, reducedMotion: "reduce" });
    await page.goto("file://" + p);
    // A still can't show the merge figure's motion, so it shows its script-less layout: both versions, and the merged page under them.
    await page.evaluate(() => { for (const f of document.querySelectorAll("[data-merge]")) { const c = f.cloneNode(true); c.classList.remove("is-live", "is-merged"); f.replaceWith(c); c.parentElement.querySelector(".replay").hidden = true; } });
    await page.evaluate(async () => { await document.fonts.ready; for (const i of document.images) { i.loading = "eager"; } await Promise.all([...document.images].map(i => i.decode().catch(() => {}))); });
    const over = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    if (over > 0) console.log(`!! ${name} at ${width}: scrolls sideways by ${over}px`);
    await page.screenshot({ path: join(out, `${name}-${width}-${scheme}.png`), fullPage: true });
    if (slices) {
      mkdirSync(slices, { recursive: true });
      const h = await page.evaluate(() => document.documentElement.scrollHeight);
      const step = width === 1440 ? 1000 : 1500;
      for (let y = 0, i = 0; y < h; y += step, i++) await page.screenshot({ path: join(slices, `${name}-${width}-${scheme}-${String(i).padStart(2, "0")}.png`), fullPage: true, clip: { x: 0, y, width, height: Math.min(step, h - y) } });
    }
    await page.close();
  }
  console.log(name);
}
await browser.close();
