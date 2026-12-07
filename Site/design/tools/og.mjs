// One Open Graph image per page and language, in the Branding share-card style
// (Branding/src/og/share-card-*.html): the page title with the caret, a rule,
// the wordmark and the site address. 1200x630 at 2x.
// Usage: node tools/og.mjs  → og/<page>-<lang>.png (and the HTML it was shot from in og/src/)
import { writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { launch, design } from "./pw.mjs";
import en from "../src/en.mjs";
import ko from "../src/ko.mjs";
const shared = "../../../../Branding/src/_shared";
mkdirSync(join(design, "og/src"), { recursive: true });
const browser = await launch();
for (const t of [en, ko]) for (const [page, title] of Object.entries(t.og)) {
  const html = `<!doctype html><meta charset="utf-8"><meta name="size" content="1200x630"><link rel="stylesheet" href="${shared}/brand.css"><script src="${shared}/apple-curves.js"></script><script src="${shared}/marks.js"></script><link rel="stylesheet" href="${shared}/share-card.css">
<body class=""><div class="title" lang="${t.lang}">${title}<span class="caret"></span></div><div class="rule"></div><bit-mark kind="wordmark"></bit-mark><div class="url">bit.injoon5.com</div></body>\n`;
  const file = join(design, `og/src/${page}-${t.lang}.html`); writeFileSync(file, html);
  const p = await browser.newPage({ viewport: { width: 1200, height: 630 }, deviceScaleFactor: 2 });
  await p.goto("file://" + file); await p.evaluate(() => document.fonts.ready); await p.waitForTimeout(250);
  await p.screenshot({ path: join(design, `og/${page}-${t.lang}.png`) }); await p.close();
  console.log(`og/${page}-${t.lang}.png`);
}
await browser.close();
