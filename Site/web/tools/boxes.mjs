// Compares element boxes between a design mockup and the built page.
// Usage: node tools/boxes.mjs <mockup path under Site/design/pages> <site path> [width] [scheme]
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { serve } from "./serve.mjs";
import { launch } from "../../design/tools/pw.mjs";
const web = join(dirname(fileURLToPath(import.meta.url)), "..");
const [mock, path, width = "1440", scheme = "light"] = process.argv.slice(2);
const server = await serve(); const browser = await launch();
const dump = async (url) => {
  const page = await browser.newPage({ viewport: { width: +width, height: 900 }, colorScheme: scheme, reducedMotion: "reduce" });
  await page.goto(url);
  await page.evaluate(() => { for (const f of document.querySelectorAll("[data-merge]")) { const c = f.cloneNode(true); c.classList.remove("is-live", "is-merged"); f.replaceWith(c); c.parentElement.querySelector(".replay").hidden = true; } });
  await page.evaluate(async () => { await document.fonts.ready; for (const i of document.images) i.loading = "eager"; await Promise.all([...document.images].map((i) => i.decode().catch(() => {}))); });
  const r = await page.evaluate(() => [...document.body.querySelectorAll("*")].filter(e => (!e.closest("svg") || e.tagName === "svg") && !["SCRIPT", "SOURCE", "STYLE", "LINK", "PICTURE"].includes(e.tagName)).map((e) => {
    const b = e.getBoundingClientRect();
    const id = e.tagName.toLowerCase() + (e.className && typeof e.className === "string" ? "." + e.className.trim().split(/\s+/).join(".") : "");
    return [id, Math.round(b.x * 10) / 10, Math.round((b.y + scrollY) * 10) / 10, Math.round(b.width * 10) / 10, Math.round(b.height * 10) / 10, (e.textContent || "").trim().slice(0, 30)];
  }));
  await page.close(); return r;
};
const A = await dump("file://" + join(web, "../design/pages", mock));
const B = await dump(`http://127.0.0.1:${server.address().port}${path}`);
let shown = 0;
for (let i = 0; i < Math.min(A.length, B.length) && shown < 25; i++) {
  const a = A[i], b = B[i];
  if (a[0] !== b[0]) { console.log("structure differs at", i, a.join(" | "), " vs ", b.join(" | ")); break; }
  if (a.slice(1, 5).join() !== b.slice(1, 5).join()) { console.log("design", a.join(" | ")); console.log("web   ", b.join(" | ")); shown++; }
}
if (A.length !== B.length) console.log("element count", A.length, B.length);
await browser.close(); server.close();
