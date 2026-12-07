// Captures real share pages. Each address is a page shared from a scratch bit (-BitSharePage) to a local
// `wrangler dev` server; this opens it in Chromium and saves the top of it. See SPEC.md, Share page.
// Usage: node tools/shoot-share.mjs <name>=<url> …   → shots/share-<name>-<light|dark>.png (600 × 760 CSS px at 2x)
import { join } from "node:path";
import { launch, design } from "./pw.mjs";
const browser = await launch();
for (const arg of process.argv.slice(2)) {
  const [name, url] = arg.split(/=(.*)/);
  for (const scheme of ["light", "dark"]) {
    const page = await browser.newPage({ viewport: { width: 600, height: 760 }, deviceScaleFactor: 2, colorScheme: scheme });
    await page.goto(url, { waitUntil: "networkidle" });
    await page.screenshot({ path: join(design, `shots/share-${name}-${scheme}.png`) });
    await page.close(); console.log(`shots/share-${name}-${scheme}.png`);
  }
}
await browser.close();
