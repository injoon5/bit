// Renders every src/**/*.html to out/<same path>.png at the size its
// <meta name="size" content="WxH"> names (default 1200x630).
// Rendered at 2x unless <meta name="scale" content="N"> says otherwise, and
// <meta name="transparent" content="yes"> for a transparent background.
// Usage: node render.mjs [substring filter]
import { chromium } from "playwright-core";
import { readFileSync, readdirSync, statSync, mkdirSync, existsSync, copyFileSync, writeFileSync } from "node:fs";
import { join, dirname, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { homedir } from "node:os";

const root = dirname(fileURLToPath(import.meta.url));
const src = join(root, "src"), out = join(root, "out");
const filter = process.argv[2] ?? "";
const walk = d => readdirSync(d).flatMap(f => { const p = join(d, f); return statSync(p).isDirectory() ? walk(p) : [p]; });
const pages = walk(src).filter(p => p.endsWith(".html") && p.includes(filter));

// Use whichever Playwright Chromium is cached.
const cache = join(homedir(), "Library/Caches/ms-playwright");
const dir = existsSync(cache) && readdirSync(cache).filter(d => /^chromium-\d+$/.test(d)).sort().pop();
const exe = dir && join(cache, dir, "chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing");
const browser = await chromium.launch(exe && existsSync(exe) ? { executablePath: exe } : {});
for (const p of pages) {
  const html = readFileSync(p, "utf8");
  const meta = n => html.match(new RegExp(`<meta name="${n}" content="([^"]+)"`))?.[1];
  const [w, h] = (meta("size") ?? "1200x630").split("x").map(Number);
  // At least 2x by default; <meta name="scale" content="1"> pins an exact pixel size (e.g. the 180 touch icon).
  const scale = Number(meta("scale") ?? 2);
  const page = await browser.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: scale });
  await page.goto("file://" + p);
  await page.evaluate(() => document.fonts.ready);
  const dest = join(out, relative(src, p)).replace(/\.html$/, ".png");
  mkdirSync(dirname(dest), { recursive: true });
  // Keep the previous render: process/<path>-v<N>.png, when it changed.
  const prev = existsSync(dest) ? readFileSync(dest) : null;
  const png = await page.screenshot({ omitBackground: meta("transparent") === "yes" });
  if (prev && !prev.equals(png)) {
    const base = join(root, "process", relative(out, dest)).replace(/\.png$/, "");
    mkdirSync(dirname(base), { recursive: true });
    let n = 1;
    while (existsSync(`${base}-v${n}.png`)) n++;
    copyFileSync(dest, `${base}-v${n}.png`);
  }
  writeFileSync(dest, png);
  await page.close();
  console.log(relative(root, dest), `${w * scale}x${h * scale}`);
}
await browser.close();
