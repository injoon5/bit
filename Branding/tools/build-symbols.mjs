// Writes the empty-state symbols to ../symbols/<name>.svg as SF Symbols
// templates (v3.0: Ultralight-S, Regular-S and Black-S, which Xcode
// interpolates into every weight and scale).
// Each symbol is the brand's ring and caret, drawn as SF-weight strokes and
// outlined here, so the three weights always have the same path structure.
// Usage: node tools/build-symbols.mjs   (then tools/render-symbols.sh for the preview images)
import { writeFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");

// Units are SF's at 100 pt: baseline y = 0, cap line y = -70.459, y grows down.
const CAP = 70.459, MID = -CAP / 2;
// Stroke and overall size per weight, measured from SF's own circle at 100 pt,
// small scale: strokes 2.0, 7.5 and 14.2 on diameters 74, 79 and 84.
const WEIGHTS = {
  "Ultralight-S": { w: 2, k: 0.94, col: 559.711 },
  "Regular-S": { w: 7.5, k: 1, col: 1449.84 },
  "Black-S": { w: 14.2, k: 1.06, col: 2933.4 },
};
const MARGIN = 9;

const n = v => String(Math.round(v * 1000) / 1000);
const K = 0.5522847498;

// Outlines. Every one starts with M and ends with Z; arcs are cubic quarters or less.
const arcTo = (cx, cy, r, a0, a1) => {
  // One cubic from angle a0 to a1 (radians, |a1 - a0| <= 90 deg). Returns "C…" (the start point is the current point).
  const t = (4 / 3) * Math.tan((a1 - a0) / 4);
  const [c0, s0, c1, s1] = [Math.cos(a0), Math.sin(a0), Math.cos(a1), Math.sin(a1)];
  return `C${n(cx + r * (c0 - t * s0))} ${n(cy + r * (s0 + t * c0))} ${n(cx + r * (c1 + t * s1))} ${n(cy + r * (s1 - t * c1))} ${n(cx + r * c1)} ${n(cy + r * s1)}`;
};
const arcs = (cx, cy, r, a0, a1, parts) =>
  Array.from({ length: parts }, (_, i) => arcTo(cx, cy, r, a0 + ((a1 - a0) * i) / parts, a0 + ((a1 - a0) * (i + 1)) / parts)).join("");
const pt = (cx, cy, r, a) => `${n(cx + r * Math.cos(a))} ${n(cy + r * Math.sin(a))}`;
const rad = d => (d * Math.PI) / 180;

// A full ring: centre line radius rc, stroke w.
const ring = (cx, cy, rc, w) => {
  const o = rc + w / 2, i = rc - w / 2;
  return `M${pt(cx, cy, o, 0)}${arcs(cx, cy, o, 0, 2 * Math.PI, 4)}Z` + `M${pt(cx, cy, i, 0)}${arcs(cx, cy, i, 0, -2 * Math.PI, 4)}Z`;
};
// A line with round caps (the caret, a handle, a check's arm).
const capsule = (x1, y1, x2, y2, w) => {
  const a = Math.atan2(y2 - y1, x2 - x1), h = w / 2;
  return `M${pt(x1, y1, h, a - Math.PI / 2)}L${pt(x2, y2, h, a - Math.PI / 2)}${arcs(x2, y2, h, a - Math.PI / 2, a + Math.PI / 2, 2)}` +
    `L${pt(x1, y1, h, a + Math.PI / 2)}${arcs(x1, y1, h, a + Math.PI / 2, a + (3 * Math.PI) / 2, 2)}Z`;
};
// Part of a ring from a0 to a1 (degrees, clockwise on screen), round caps. parts: cubics per side.
const arc = (cx, cy, rc, d0, d1, w, parts = 2) => {
  const a0 = rad(d0), a1 = rad(d1), o = rc + w / 2, i = rc - w / 2, h = w / 2;
  const e1x = cx + rc * Math.cos(a1), e1y = cy + rc * Math.sin(a1), e0x = cx + rc * Math.cos(a0), e0y = cy + rc * Math.sin(a0);
  return `M${pt(cx, cy, o, a0)}${arcs(cx, cy, o, a0, a1, parts)}${arcs(e1x, e1y, h, a1, a1 + Math.PI, 2)}` +
    `${arcs(cx, cy, i, a1, a0, parts)}${arcs(e0x, e0y, h, a0 + Math.PI, a0 + 2 * Math.PI, 2)}Z`;
};
// A dashed ring: count dashes, one centred on `at` degrees.
const dashes = (cx, cy, rc, w, count, at) => {
  const period = 360 / count, gap = 3.5 + 0.2 * w;                    // clear space between two round caps
  const sweep = Math.max(period - ((w + gap) / (2 * Math.PI * rc)) * 360, 1);
  return Array.from({ length: count }, (_, i) => arc(cx, cy, rc, at + i * period - sweep / 2, at + i * period + sweep / 2, w, 1)).join("");
};

// The shared proportions: a caret 86 tall standing where SF's trash stands (its foot on
// the foot of SF's circle), and a ring 60 across whose left edge is the caret's and which
// sits a little above the caret's foot, as in the mark (ring 400 on a 608 caret, 32 above its foot).
const FOOT = MID + 39.5, TOP = FOOT - 86, D = 60, LIFT = 4.5;
const caret = (x, w, top = TOP, foot = FOOT) => capsule(x, top + w / 2, x, foot - w / 2, w);

const SYMBOLS = {
  // The mark with its ring still to be written: nothing here yet.
  "bit.empty": { width: D, draw: w => {
    const x0 = -D / 2, rc = D / 2 - w / 2;
    return dashes(0, FOOT - LIFT - D / 2, rc, w, 5, 180) + caret(x0 + w / 2, w);
  } },
  // The search sticker: the ring is a lens, the caret turns 45 degrees into its handle.
  // The lens is dashed: it found nothing.
  "bit.search": { width: 80, draw: w => {
    const rc = 28 - w / 2, cx = -11, cy = MID - 11, d = Math.SQRT1_2;
    return dashes(cx, cy, rc, w, 5, 45) + capsule(cx + rc * d, cy + rc * d, cx + (rc + 30 + w / 2) * d, cy + (rc + 30 + w / 2) * d, w);
  } },
  // A bin from the same two parts: half a ring between two short carets, and the caret
  // as a lid with half a small ring for its handle, lifted. Open and empty.
  "bit.trash": { width: 70, draw: w => {
    const r = 28 - w / 2, cy = FOOT - w / 2 - r, top = MID - 12;
    const a = rad(-10), lx = 0.5, ly = TOP + 19, half = 35 - w / 2, hr = 6 + w * 0.25;
    return arc(lx, ly, hr, 180 - 10, 360 - 10, w, 2) + arc(0, cy, r, 0, 180, w, 2) + capsule(-r, top, -r, cy, w) + capsule(r, top, r, cy, w) +
      capsule(lx - half * Math.cos(a), ly - half * Math.sin(a), lx + half * Math.cos(a), ly + half * Math.sin(a), w);
  } },
  // The mark with a check in its ring: every task is done.
  "bit.checkmark": { width: D, draw: w => {
    const x0 = -D / 2, rc = D / 2 - w / 2, cy = FOOT - LIFT - D / 2, c = Math.min(w, 10) * 0.88, s = 1 - (w - 7.5) * 0.024;
    const p = [[-10.5, 0.5], [-3.5, 7.5], [10.5, -7.5]].map(([x, y]) => [x * s + 1, cy + y * s]);
    return ring(0, cy, rc, w) + caret(x0 + w / 2, w) + capsule(...p[0], ...p[1], c) + capsule(...p[1], ...p[2], c);
  } },
  // The in-sync sticker, b meeting d on one caret: both sides are the same.
  "bit.same": { width: 0, draw: w => {
    const d = 52, rc = d / 2 - w / 2, cy = FOOT - LIFT - d / 2;
    return ring(-rc, cy, rc, w) + ring(rc, cy, rc, w) + caret(0, w);
  }, widthFor: w => 2 * 52 - w },
};

const scale = (d, k) => d.replace(/([MLC])([^MLCZ]*)/g, (_, c, args) => {
  const v = args.trim().split(/[\s,]+/).map(Number);
  return c + v.map((x, i) => n(i % 2 ? MID + (x - MID) * k : x * k)).join(" ");
});
const shift = (d, dx) => d.replace(/([MLC])([^MLCZ]*)/g, (_, c, args) => {
  const v = args.trim().split(/[\s,]+/).map(Number);
  return c + v.map((x, i) => n(i % 2 ? x : x + dx)).join(" ");
});

const T = "stroke:none;fill:black;font-family:SF Pro,SF Pro Display,SF Pro Text,sans-serif;";
const template = (name, sym) => {
  let guides = "", groups = "";
  for (const [id, { w, k, col }] of Object.entries(WEIGHTS)) {
    const width = (sym.widthFor ? sym.widthFor(w) : sym.width) * k;
    const d = shift(scale(sym.draw(w), k), width / 2), x = col - width / 2;
    guides += `  <line id="left-margin-${id}" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" x1="${n(x - MARGIN)}" x2="${n(x - MARGIN)}" y1="600.785" y2="720.121"/>\n` +
      `  <line id="right-margin-${id}" style="fill:none;stroke:#00AEEF;stroke-width:0.5;opacity:1.0;" x1="${n(x + width + MARGIN)}" x2="${n(x + width + MARGIN)}" y1="600.785" y2="720.121"/>\n`;
    groups += `  <g id="${id}" transform="matrix(1 0 0 1 ${n(x)} 696)">\n   <path d="${d}"/>\n  </g>\n`;
  }
  const label = (x, s) => `  <text style="${T}text-anchor:middle;" transform="matrix(1 0 0 1 ${x} 322)">${s}</text>\n`;
  return `<?xml version="1.0" encoding="UTF-8"?>
<!--Generator: bit Branding/tools/build-symbols.mjs-->
<!DOCTYPE svg
PUBLIC "-//W3C//DTD SVG 1.1//EN"
       "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
<svg version="1.1" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="3300" height="2200">
 <g id="Notes">
  <rect height="2200" id="artboard" style="fill:white;opacity:1" width="3300" x="0" y="0"/>
  <line style="fill:none;stroke:black;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="292" y2="292"/>
  <text style="${T}font-weight:bold;" transform="matrix(1 0 0 1 263 322)">Weight/Scale Variations</text>
${label(559.711, "Ultralight")}${label(856.422, "Thin")}${label(1153.13, "Light")}${label(1449.84, "Regular")}${label(1746.56, "Medium")}${label(2043.27, "Semibold")}${label(2339.98, "Bold")}${label(2636.69, "Heavy")}${label(2933.4, "Black")}  <line style="fill:none;stroke:black;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="1903" y2="1903"/>
  <text id="template-version" style="${T}text-anchor:end;" transform="matrix(1 0 0 1 3036 1933)">Template v.3.0</text>
  <text style="${T}text-anchor:end;" transform="matrix(1 0 0 1 3036 1951)">Requires Xcode 14 or greater</text>
  <text id="descriptive-name" style="${T}text-anchor:end;" transform="matrix(1 0 0 1 3036 1969)">${name}</text>
  <text style="${T}text-anchor:end;" transform="matrix(1 0 0 1 3036 1987)">Typeset at 100 points</text>
  <text style="${T}" transform="matrix(1 0 0 1 263 726)">Small</text>
  <text style="${T}" transform="matrix(1 0 0 1 263 1156)">Medium</text>
  <text style="${T}" transform="matrix(1 0 0 1 263 1586)">Large</text>
 </g>
 <g id="Guides">
  <line id="Baseline-S" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="696" y2="696"/>
  <line id="Capline-S" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="625.541" y2="625.541"/>
  <line id="Baseline-M" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="1126" y2="1126"/>
  <line id="Capline-M" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="1055.54" y2="1055.54"/>
  <line id="Baseline-L" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="1556" y2="1556"/>
  <line id="Capline-L" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="1485.54" y2="1485.54"/>
${guides} </g>
 <g id="Symbols">
${groups} </g>
</svg>
`;
};

mkdirSync(join(root, "symbols"), { recursive: true });
for (const [name, sym] of Object.entries(SYMBOLS)) {
  writeFileSync(join(root, "symbols", name + ".svg"), template(name, sym));
  console.log("symbols/" + name + ".svg");
}
