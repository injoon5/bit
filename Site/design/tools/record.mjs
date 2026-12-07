// Records the page's motion (not reduced) as video, for checking timing with contact_sheet.mjs.
// Usage: node tools/record.mjs <outdir>  → hero.webm (home load), merge.webm (features, merge figure),
//        reveal.webm (home, scrolling to the sync capture), toc.webm (self-host, the marker sliding)
import { mkdirSync, renameSync } from "node:fs";
import { join } from "node:path";
import { launch, design } from "./pw.mjs";
const out = process.argv[2]; mkdirSync(out, { recursive: true });
const browser = await launch();
const clip = async (name, file, run) => {
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, recordVideo: { dir: out, size: { width: 1280, height: 800 } } });
  const page = await ctx.newPage();
  await page.goto("file://" + join(design, "pages", file)); await run(page);
  const v = page.video(); await ctx.close(); renameSync(await v.path(), join(out, name + ".webm")); console.log(name);
};
await clip("hero", "index.html", p => p.waitForTimeout(5200));
await clip("merge", "features.html", async p => { await p.waitForTimeout(400); await p.evaluate(() => document.querySelector("#merge").scrollIntoView({ block: "center" })); await p.waitForTimeout(3000); await p.click(".replay"); await p.waitForTimeout(3400); });
await clip("reveal", "index.html", async p => { await p.waitForTimeout(400); await p.evaluate(() => scrollTo({ top: document.querySelector("#sync").offsetTop - 80, behavior: "smooth" })); await p.waitForTimeout(2400); });
await clip("toc", "self-host.html", async p => { await p.waitForTimeout(400); for (const id of ["s2", "s4", "s6", "s1"]) { await p.evaluate((id) => document.querySelector("#" + id).scrollIntoView(), id); await p.waitForTimeout(700); } });
await browser.close();
