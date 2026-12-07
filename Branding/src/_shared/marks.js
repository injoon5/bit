// The bit marks, as SVG strings. One source for the rendered pages
// (<bit-mark>) and for the files in ../svg (build-svg.mjs).
// Geometry is copied from Apps/Shared/AppIcon.icon, Server/public/favicon.svg
// and ShareCard.drawWordmark. Don't redraw it here.
(() => {
  const C = {
    ink: "#1B1B1F", paper: "#F8F7F5", white: "#FFFFFF", snow: "#F0F0F2",
    juhong: "#F53B12", juhongDark: "#FF5A2B",
  };
  // Glyph b, 400 x 608: the ring cut flat behind the caret's midline.
  const bRing = "M56 237.205A200 200 0 1 1 56 514.795ZM112 376A88 88 0 1 0 288 376A88 88 0 1 0 112 376Z";
  const dRing = "M344 237.205A200 200 0 1 0 344 514.795ZM112 376A88 88 0 1 0 288 376A88 88 0 1 0 112 376Z";
  // Wordmark, 872 x 608.
  const wRing = "M42 253.379A200 200 0 1 1 42 498.621ZM84 376A116 116 0 1 0 316 376A116 116 0 1 0 84 376Z";
  // ix: the i's left edge. 484 in ShareCard.swift today; 478 refined.
  const wRest = (ink, ix = 478) =>
    `<rect x="${ix}" y="176" width="84" height="400" rx="42" fill="${ink}"/>` +
    `<circle cx="${ix + 42}" cy="56" r="48" fill="${ink}"/>` +
    `<path d="M714 114V438A96 96 0 0 0 810 534H830" fill="none" stroke="${ink}" stroke-width="84" stroke-linecap="round"/>` +
    `<path d="M664 212H796" fill="none" stroke="${ink}" stroke-width="72" stroke-linecap="round"/>`;

  const glyph = (kind, { ink = "currentColor", caret = "var(--caret, #F53B12)" } = {}) =>
    kind === "d"
      ? `<path fill-rule="evenodd" d="${dRing}" fill="${ink}"/><rect x="288" y="0" width="112" height="608" rx="56" fill="${caret}"/>`
      : `<path fill-rule="evenodd" d="${bRing}" fill="${ink}"/><rect x="0" y="0" width="112" height="608" rx="56" fill="${caret}"/>`;

  const wordmark = ({ ink = "currentColor", caret = "var(--caret, #F53B12)", canon = false } = {}) =>
    `<path fill-rule="evenodd" d="${wRing}" fill="${ink}"/>${wRest(ink, canon ? 484 : 478)}<rect x="0" y="0" width="84" height="608" rx="42" fill="${caret}"/>`;

  // The app-icon shape: Apple's continuous corner, exported from SwiftUI
  // (apple-curves/paths.json, loaded by apple-curves.js before this file).
  const squircle = () => globalThis.APPLE["ios-icon-1024"];

  // App icon palettes, display-p3 as in icon.json / debug-icon/colors.md.
  const p3 = (r, g, b) => `color(display-p3 ${r} ${g} ${b})`;
  const ICON = {
    b: {
      light: { bg: [p3(1, 1, 1), p3(.972, .968, .96)], caret: p3(.95, .27, .13), ring: p3(.105, .105, .12), through: .1 },
      dark: { bg: [p3(.135, .13, .132), p3(.06, .057, .057)], caret: p3(1, .38, .22), ring: p3(.94, .94, .95), through: .1 },
    },
    d: {
      light: { bg: [p3(.2, .42, .98), p3(.09, .25, .82)], caret: p3(.62, .9, 1), ring: p3(1, 1, 1), through: .16 },
      dark: { bg: [p3(.06, .1, .26), p3(.025, .045, .14)], caret: p3(.62, .9, 1), ring: p3(.38, .58, 1), through: .16 },
    },
  };
  let uid = 0;
  // The app icon on its 1024 canvas. flat: no depth (for tiny sizes).
  // Layer geometry on the 1024 canvas. canon: today's AppIcon.icon;
  // refined: the same glyph 9/8 larger about (528, 504). d mirrors b about x = 512.
  const GEO = {
    canon: { cx: 528, cy: 576, R: 200, r: 88, sx: 328, sy: 200, sw: 112, sh: 608 },
    refined: { cx: 528, cy: 585, R: 225, r: 99, sx: 303, sy: 162, sw: 126, sh: 684 },
  };
  const geo = (kind, canon) => {
    const g = { ...GEO[canon ? "canon" : "refined"] };
    if (kind === "d") { g.cx = 1024 - g.cx; g.sx = 1024 - g.sx - g.sw; }
    return g;
  };
  const ringPath = ({ cx, cy, R, r }) => `M${cx - R} ${cy}A${R} ${R} 0 1 0 ${cx + R} ${cy}A${R} ${R} 0 1 0 ${cx - R} ${cy}ZM${cx - r} ${cy}A${r} ${r} 0 1 0 ${cx + r} ${cy}A${r} ${r} 0 1 0 ${cx - r} ${cy}Z`;
  const caretRect = ({ sx, sy, sw, sh }) => `x="${sx}" y="${sy}" width="${sw}" height="${sh}" rx="${sw / 2}"`;
  const icon = (kind = "b", mode = "light", { flat = false, shape = "squircle", canon = false, pal } = {}) => {
    const p = pal || ICON[kind][mode], id = "i" + uid++;
    const g = geo(kind, canon), ring = ringPath(g), cr = caretRect(g);
    const clip = shape === "squircle" ? `<path d="${squircle()}"/>` : shape === "circle" ? `<circle cx="512" cy="512" r="512"/>` : `<rect width="1024" height="1024"/>`;
    return `<defs><linearGradient id="${id}g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${p.bg[0]}"/><stop offset="1" stop-color="${p.bg[1]}"/></linearGradient>` +
      `<clipPath id="${id}c">${clip}</clipPath><clipPath id="${id}s"><rect ${cr}/></clipPath>` +
      `<filter id="${id}f" x="-30%" y="-30%" width="160%" height="160%"><feDropShadow dx="0" dy="10" stdDeviation="14" flood-color="#000" flood-opacity="${mode === "dark" ? .45 : .2}"/></filter></defs>` +
      `<g clip-path="url(#${id}c)"><rect width="1024" height="1024" fill="url(#${id}g)"/>` +
      `<path fill-rule="evenodd" d="${ring}" fill="${p.ring}" ${flat ? "" : `filter="url(#${id}f)"`}/>` +
      `<rect ${cr} fill="${p.caret}" ${flat ? "" : `filter="url(#${id}f)"`}/>` +
      (flat ? "" : `<path fill-rule="evenodd" d="${ring}" fill="${p.ring}" opacity="${p.through}" clip-path="url(#${id}s)"/>`) +
      `</g>`;
  };

  const BIT = { C, bRing, dRing, wRing, wRest, glyph, wordmark, squircle, icon, ICON, GEO, geo, ringPath, caretRect };
  globalThis.BIT = BIT;

  if (typeof customElements !== "undefined") {
    // <bit-mark kind="wordmark|b|d|icon" letter="b|d" mode="light|dark" flat shape>
    customElements.define("bit-mark", class extends HTMLElement {
      connectedCallback() {
        const k = this.getAttribute("kind") || "wordmark";
        const [vb, body] =
          k === "icon" ? ["0 0 1024 1024", icon(this.getAttribute("letter") || "b", this.getAttribute("mode") || "light", { flat: this.hasAttribute("flat"), canon: this.hasAttribute("canon"), shape: this.getAttribute("shape") || "squircle" })]
          : k === "wordmark" ? ["0 0 872 608", wordmark({ canon: this.hasAttribute("canon") })]
          : ["0 0 400 608", glyph(k)];
        this.style.display ||= "inline-block";
        this.style.lineHeight = "0";
        this.innerHTML = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${vb}" style="height:100%;width:auto;display:block;overflow:visible">${body}</svg>`;
      }
    });
  }
})();
