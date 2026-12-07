// Writes the vector deliverables (svg/, debug-icon/, refined/) from the one
// geometry source, src/_shared/marks.js. Usage: node build-svg.mjs
import { writeFileSync, mkdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
const root = dirname(fileURLToPath(import.meta.url));
writeFileSync(join(root, "src/_shared/apple-curves.js"), "// Generated from ../../apple-curves/paths.json (Apple's continuous corners). Don't edit; rerun build-svg.mjs.\nglobalThis.APPLE = " + JSON.stringify(JSON.parse(readFileSync(join(root, "apple-curves/paths.json"), "utf8")), null, 1) + ";\n");
for (const f of ["apple-curves.js", "marks.js", "stickers.js"]) (0, eval)(readFileSync(join(root, "src/_shared", f), "utf8"));
const B = globalThis.BIT, C = B.C;
const put = (p, s) => { mkdirSync(dirname(join(root, p)), { recursive: true }); writeFileSync(join(root, p), s + "\n"); console.log(p); };
const svg = (w, h, body, title = "bit") => `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}"><title>${title}</title>${body}</svg>`;
const DEBUG = { blue: "#1F63F2", blueDeep: "#0F3FD1", cyan: "#9EE5FF", navy: "#0A1436", ringDark: "#6194FF" };

// Wordmark, 872 x 608.
put("svg/wordmark.svg", svg(872, 608, B.wordmark({ ink: C.ink, caret: C.juhong })));
put("svg/wordmark-dark.svg", svg(872, 608, B.wordmark({ ink: C.snow, caret: C.juhongDark })));
put("svg/wordmark-mono-ink.svg", svg(872, 608, B.wordmark({ ink: C.ink, caret: C.ink })));
put("svg/wordmark-mono-white.svg", svg(872, 608, B.wordmark({ ink: "#FFFFFF", caret: "#FFFFFF" })));
put("svg/wordmark-auto.svg", svg(872, 608, `<style>.k{fill:${C.ink};stroke:${C.ink}}.c{fill:${C.juhong}}@media(prefers-color-scheme:dark){.k{fill:${C.snow};stroke:${C.snow}}.c{fill:${C.juhongDark}}}</style>` +
  B.wordmark({ ink: "@K", caret: "@C" }).replace(/fill="none" stroke="@K"/g, 'fill="none" class="k" style="fill:none"').replace(/fill="@K"/g, 'class="k" style="stroke:none"').replace(/fill="@C"/g, 'class="c"')));
// Knockout: the wordmark cut out of an ink plate (one colour, for stamps and embossing).
put("svg/wordmark-knockout.svg", svg(1256, 992, `<mask id="m"><rect width="1256" height="992" fill="#fff"/><g transform="translate(192 192)">${B.wordmark({ ink: "#000", caret: "#000" })}</g></mask><rect width="1256" height="992" rx="192" fill="${C.ink}" mask="url(#m)"/>`));

// Glyphs, 400 x 608.
put("svg/mark-b.svg", svg(400, 608, B.glyph("b", { ink: C.ink, caret: C.juhong })));
put("svg/mark-b-dark.svg", svg(400, 608, B.glyph("b", { ink: C.snow, caret: C.juhongDark })));
put("svg/mark-b-mono-ink.svg", svg(400, 608, B.glyph("b", { ink: C.ink, caret: C.ink })));
put("svg/mark-b-mono-white.svg", svg(400, 608, B.glyph("b", { ink: "#FFFFFF", caret: "#FFFFFF" })));
put("svg/mark-d-debug.svg", svg(400, 608, B.glyph("d", { ink: DEBUG.blue, caret: DEBUG.cyan }), "bit Debug"));

// Flat icon tiles in sRGB (web use; the app icon itself is the .icon bundle).
const tile = (kind, bg, ring, caret) => {
  const g = B.geo(kind, false);
  return `<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${bg[0]}"/><stop offset="1" stop-color="${bg[1]}"/></linearGradient></defs>` +
    `<path d="${B.squircle()}" fill="url(#g)"/><path fill-rule="evenodd" d="${B.ringPath(g)}" fill="${ring}"/><rect ${B.caretRect(g)} fill="${caret}"/>`;
};
put("svg/icon-tile.svg", svg(1024, 1024, tile("b", ["#FFFFFF", "#F8F7F5"], C.ink, C.juhong)));
put("svg/icon-tile-dark.svg", svg(1024, 1024, tile("b", ["#222122", "#0F0F0F"], C.snow, C.juhongDark)));
put("svg/icon-tile-debug.svg", svg(1024, 1024, tile("d", [DEBUG.blue, DEBUG.blueDeep], "#FFFFFF", DEBUG.cyan), "bit Debug"));
put("svg/icon-tile-debug-dark.svg", svg(1024, 1024, tile("d", ["#0F1A42", "#060B24"], DEBUG.ringDark, DEBUG.cyan), "bit Debug"));
// Debug favicon: a tile, so it reads on any tab colour and never as the real b.
put("svg/favicon-debug.svg", svg(864, 864, `<path transform="scale(.84375)" d="${B.squircle()}" fill="${DEBUG.blue}"/><g transform="translate(232 128)"><path fill-rule="evenodd" d="${B.dRing}" fill="#FFFFFF"/><rect x="288" y="0" width="112" height="608" rx="56" fill="${DEBUG.cyan}"/></g>`, "bit Debug"));
// Lockup: tile + wordmark, baseline shared, gap = one ring radius.
const lock = (ink, caret, t) => svg(2240, 1024, `<g>${t}</g><g transform="translate(1224 228) scale(1.125)">${B.wordmark({ ink, caret })}</g>`);
put("svg/lockup.svg", lock(C.ink, C.juhong, tile("b", ["#FFFFFF", "#F1EFEB"], C.ink, C.juhong)));
put("svg/lockup-dark.svg", lock(C.snow, C.juhongDark, tile("b", ["#222122", "#0F0F0F"], C.snow, C.juhongDark)));

// Stickers.
for (const n of B.stickers) { const s = B.sticker(n, { ink: C.ink, caret: C.juhong }); put(`svg/stickers/${n}.svg`, svg(s.w, s.h, s.body, n)); }

// Icon Composer layers: single uncoloured shapes on the 1024 canvas.
const layer = body => `<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">${body}</svg>`;
const layers = (dir, kind, canon) => { const g = B.geo(kind, canon);
  put(`${dir}/ring.svg`, layer(`<path fill-rule="evenodd" d="${B.ringPath(g)}"/>`));
  put(`${dir}/caret.svg`, layer(`<rect ${B.caretRect(g)}/>`)); };
layers("debug-icon", "d", false);
layers("debug-icon/canon-size", "d", true);
layers("refined/AppIcon", "b", false);
put("refined/wordmark.svg", svg(872, 608, B.wordmark({ ink: C.ink, caret: C.juhong })));
