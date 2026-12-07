// Shared Playwright launcher: playwright-core from Branding/node_modules and the cached Chromium, as Branding/render.mjs does.
import { readdirSync, existsSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { homedir } from "node:os";
export const design = join(dirname(fileURLToPath(import.meta.url)), "..");
export const repo = join(design, "../..");
const { chromium } = await import(join(repo, "Branding/node_modules/playwright-core/index.mjs"));
export async function launch(args = []) {
  const cache = join(homedir(), "Library/Caches/ms-playwright");
  const dir = existsSync(cache) && readdirSync(cache).filter(d => /^chromium-\d+$/.test(d)).sort().pop();
  const exe = dir && join(cache, dir, "chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing");
  return chromium.launch({ ...(exe && existsSync(exe) ? { executablePath: exe } : {}), args });
}
