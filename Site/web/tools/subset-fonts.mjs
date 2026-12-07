// After `astro build`: cuts dist/fonts/PretendardVariable.woff2 (2 MB, all of Hangul) down to
// the characters the built pages use, keeping the weight axis. public/ keeps the full font,
// so a copy change only needs a rebuild. Printable ASCII is always kept for text the
// scripts write at runtime (copy buttons, the live demo).
import { readFileSync, writeFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import subsetFont from "subset-font";

const dist = new URL("../dist/", import.meta.url).pathname;
const files = (dir) => readdirSync(dir).flatMap((f) => {
  const p = join(dir, f);
  return statSync(p).isDirectory() ? files(p) : p.endsWith(".html") || p.endsWith(".js") ? [p] : [];
});
const decode = (s) => s
  .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)))
  .replace(/&#(\d+);/g, (_, d) => String.fromCodePoint(+d));
let text = "";
for (const f of files(dist)) text += decode(readFileSync(f, "utf8"));
for (let c = 0x20; c < 0x7f; c++) text += String.fromCharCode(c);
const chars = [...new Set(text)].join("");

const path = join(dist, "fonts/PretendardVariable.woff2");
const full = readFileSync(path);
const cut = await subsetFont(full, chars, { targetFormat: "woff2" });
writeFileSync(path, cut);
console.log(`Pretendard: ${[...chars].length} characters, ${(full.length / 1024).toFixed(0)} KB → ${(cut.length / 1024).toFixed(0)} KB`);
