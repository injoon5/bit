// Writes the static mockups: pages/*.html and pages/ko/*.html from src/pages.mjs
// and the copy in src/en.mjs, src/ko.mjs; pages/tokens.plain.css from tokens.css;
// copy/en.md and copy/ko.md from the same copy objects.
// Usage: node build.mjs
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import en from "./src/en.mjs";
import ko from "./src/ko.mjs";
import { pages, serverPage } from "./src/pages.mjs";

const root = dirname(fileURLToPath(import.meta.url));
const out = (p, s) => { mkdirSync(dirname(join(root, p)), { recursive: true }); writeFileSync(join(root, p), s); };

// tokens.css is a Tailwind v4 theme. For plain CSS: @theme becomes :root, its
// @keyframes move out, @custom-variant goes, and the fonts load from Branding/.
let tokens = readFileSync(join(root, "tokens.css"), "utf8");
const frames = [...tokens.matchAll(/^\s*@keyframes [^\n]+$/gm)].map(m => m[0].trim());
tokens = tokens.replace(/^\s*@keyframes [^\n]+\n/gm, "").replace(/^@custom-variant[^\n]*\n/m, "")
  .replace("@theme {", ":root {").replace("@layer base {", "@media all {").replace(/url\("\/fonts\//g, 'url("../../../Branding/fonts/')
  .replace(/font-display: swap/g, "font-display: block");
out("pages/tokens.plain.css", "/* Written by build.mjs from ../tokens.css. Don't edit. */\n" + tokens + "\n" + frames.join("\n") + "\n");

for (const t of [en, ko]) {
  for (const [file, make] of Object.entries(pages)) out(`pages/${t.base}${file}.html`, make(t));
}
out("pages/server.html", serverPage(en, false));
out("pages/server-setup.html", serverPage(en, true));

// The copy as markdown, for reading and review. Keys become headings.
const md = (t) => {
  const lines = [`# bit.injoon5.com copy (${t.lang})`, "", "Written from `src/" + t.lang + ".mjs` by build.mjs; edit the copy there. Inline HTML is part of the copy.", ""];
  const walk = (v, path) => {
    if (typeof v === "string") { lines.push(`- **${path.at(-1)}**: ${v}`); return; }
    if (Array.isArray(v)) {
      if (v.every(x => typeof x === "string")) { lines.push(`- **${path.at(-1)}**:`); v.forEach(x => lines.push(`  - ${x}`)); return; }
      if (v.every(x => Array.isArray(x) && x.every(y => typeof y === "string"))) { lines.push(`- **${path.at(-1)}**:`); v.forEach(x => lines.push(`  - ${x.join(" | ")}`)); return; }
      v.forEach((x, i) => walk(x, [...path, `${path.at(-1)} ${i + 1}`])); return;
    }
    if (path.length) lines.push("", `${"#".repeat(Math.min(path.length + 1, 4))} ${path.join(" / ")}`, "");
    for (const [k, x] of Object.entries(v)) if (typeof x !== "object") walk(x, [...path, k]);
    for (const [k, x] of Object.entries(v)) if (typeof x === "object") walk(x, [...path, k]);
  };
  walk(t, []);
  return lines.join("\n").replace(/\n{3,}/g, "\n\n") + "\n";
};
out("copy/en.md", md(en));
out("copy/ko.md", md(ko));
console.log("built", Object.keys(pages).length * 2 + 2, "pages");
