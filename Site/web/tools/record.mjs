// Records the merge figure on the Features page (motion not reduced) to a webm: it plays once in view,
// then Replay runs it again. Usage: node tools/record.mjs <out.webm> [--design] [--width 1280]
// --design records the mockup (Site/design/pages/features.html) instead of the built site.
import { mkdirSync, renameSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { serve } from "./serve.mjs";
import { launch } from "../../design/tools/pw.mjs";
const args = process.argv.slice(2);
const out = args.find((a) => a.endsWith(".webm")) ?? "renders/merge.webm";
const width = Number(args[args.indexOf("--width") + 1]) || 1280;
const design = args.includes("--design");
const web = join(dirname(fileURLToPath(import.meta.url)), "..");
const server = design ? null : await serve();
const url = design ? "file://" + join(web, "../design/pages/features.html") : `http://127.0.0.1:${server.address().port}/features`;
mkdirSync(dirname(out), { recursive: true });
const browser = await launch();
const size = { width, height: 800 };
const ctx = await browser.newContext({ viewport: size, recordVideo: { dir: dirname(out), size } });
const page = await ctx.newPage();
await page.goto(url);
await page.evaluate(() => document.fonts.ready);
await page.waitForTimeout(400);
await page.evaluate(() => document.querySelector("#merge").scrollIntoView({ block: "center" }));
await page.waitForTimeout(3000);
await page.click(".replay");
await page.waitForTimeout(3400);
const v = page.video();
await ctx.close(); renameSync(await v.path(), out);
await browser.close(); server?.close();
console.log(out);
