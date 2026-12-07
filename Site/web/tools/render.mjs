// Renders every built page to renders/<page>-<width>-<light|dark>.png, as Site/design/render.mjs does for the
// mockups: full page at 1440 (1x) and 390 (2x), reduced motion, the merge figure in its script-less layout.
// Then compares each with Site/design/renders/ and writes renders/diff/<name>.png where they differ.
// Usage: npm run build && node tools/render.mjs [filter]
import { mkdirSync, existsSync, writeFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import sharp from "sharp";
import { serve } from "./serve.mjs";
import { launch } from "../../design/tools/pw.mjs";

const web = join(dirname(fileURLToPath(import.meta.url)), "..");
const out = join(web, "renders"), diffs = join(out, "diff"), ref = join(web, "../design/renders");
mkdirSync(diffs, { recursive: true });
const filter = process.argv[2] ?? "";
const pages = [["index", "/"], ["features", "/features"], ["download", "/download"], ["self-host", "/self-host"], ["privacy", "/privacy"], ["changelog", "/changelog"], ["404", "/404"],
  ["ko-index", "/ko"], ["ko-features", "/ko/features"], ["ko-download", "/ko/download"], ["ko-self-host", "/ko/self-host"], ["ko-privacy", "/ko/privacy"], ["ko-changelog", "/ko/changelog"], ["ko-404", "/ko/404"],
  ["server", "/server"], ["server-setup", "/server-setup"]].filter(([n]) => n.includes(filter));

async function compare(a, b) {
  const [A, B] = await Promise.all([a, b].map((p) => sharp(p).ensureAlpha().raw().toBuffer({ resolveWithObject: true })));
  if (A.info.width !== B.info.width || A.info.height !== B.info.height) return { size: `${B.info.width}x${B.info.height} (design) vs ${A.info.width}x${A.info.height}` };
  const { width, height } = A.info, d = Buffer.alloc(width * height * 4); let n = 0;
  for (let i = 0; i < A.data.length; i += 4) {
    const delta = Math.abs(A.data[i] - B.data[i]) + Math.abs(A.data[i + 1] - B.data[i + 1]) + Math.abs(A.data[i + 2] - B.data[i + 2]);
    if (delta > 24) { n++; d[i] = 255; d[i + 3] = 255; } else { d[i] = d[i + 1] = d[i + 2] = B.data[i] * 0.3 + 178; d[i + 3] = 255; }
  }
  return { n, pct: (100 * n) / (width * height), img: n ? await sharp(d, { raw: { width, height, channels: 4 } }).png().toBuffer() : null };
}

const server = await serve();
const base = `http://127.0.0.1:${server.address().port}`;
const browser = await launch();
const report = [];
for (const [name, path] of pages) {
  for (const [width, scale] of [[1440, 1], [390, 2]]) for (const scheme of ["light", "dark"]) {
    const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: scale, colorScheme: scheme, reducedMotion: "reduce" });
    await page.goto(base + path);
    await page.evaluate(() => { for (const f of document.querySelectorAll("[data-merge]")) { const c = f.cloneNode(true); c.classList.remove("is-live", "is-merged"); f.replaceWith(c); c.parentElement.querySelector(".replay").hidden = true; } });
    // The server page shows the address it is served from; renders show the design's stand-in, as a real server would show its own.
    await page.evaluate(() => { const h = document.getElementById("host"); if (h) h.textContent = "https://bit-server.you.workers.dev"; });
    await page.evaluate(async () => { await document.fonts.ready; for (const i of document.images) i.loading = "eager"; await Promise.all([...document.images].map((i) => i.decode().catch(() => {}))); });
    const over = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    const file = `${name}-${width}-${scheme}.png`;
    await page.screenshot({ path: join(out, file), fullPage: true });
    await page.close();
    const r = existsSync(join(ref, file)) ? await compare(join(out, file), join(ref, file)) : { none: true };
    if (r.img) writeFileSync(join(diffs, file), r.img);
    const line = `${file}: ${over > 0 ? `SCROLLS SIDEWAYS ${over}px; ` : ""}${r.none ? "no design render" : r.size ? "size " + r.size : r.n ? `${r.n} px differ (${r.pct.toFixed(3)}%)` : "identical"}`;
    report.push(line); console.log(line);
  }
}
await browser.close(); server.close();
writeFileSync(join(out, filter ? `report-${filter}.txt` : "report.txt"), report.join("\n") + "\n");
