// Screenshots share/not-found.html (the production copy) at phone and desktop sizes, light and dark, into out/share/.
import { chromium } from "playwright-core";
import { readdirSync, existsSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { homedir } from "node:os";
const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const cache = join(homedir(), "Library/Caches/ms-playwright");
const dir = existsSync(cache) && readdirSync(cache).filter(d => /^chromium-\d+$/.test(d)).sort().pop();
const exe = dir && join(cache, dir, "chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing");
const browser = await chromium.launch(exe && existsSync(exe) ? { executablePath: exe } : {});
for (const [name, width, height] of [["phone", 390, 760], ["desktop", 1280, 800]]) for (const scheme of ["light", "dark"]) {
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 2, colorScheme: scheme, reducedMotion: "reduce" });
  await page.goto("file://" + join(root, "share/not-found.html"));
  await page.screenshot({ path: join(root, `out/share/not-found-${name}-${scheme}.png`) });
  await page.close();
}
await browser.close();
