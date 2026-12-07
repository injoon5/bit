// Mark play: the ring and the caret, rearranged. Icon weight
// (ring R 200 / hole 88, caret 112 wide). Needs marks.js first.
(() => {
  const ring = (cx, cy, fill, extra = "") => `<path fill-rule="evenodd" d="${BIT.ringPath({ cx, cy, R: 200, r: 88 })}" fill="${fill}" ${extra}/>`;
  const bar = (x, y, h, fill, extra = "") => `<rect x="${x}" y="${y}" width="112" height="${h}" rx="56" fill="${fill}" ${extra}/>`;
  const S = {
    // name: [viewBox w, h, body(ink, caret)]
    bit: [560, 720, (i, c) => ring(336, 432, i) + bar(136, 56, 608, c)],
    "new-note": [560, 720, (i, c) => ring(336, 432, i, 'opacity=".13"') + bar(136, 56, 608, c)],
    search: [720, 720, (i, c) => ring(296, 296, i) + bar(-56, 118, 330, c, 'transform="translate(296 296) rotate(-45)"')],
    "in-sync": [900, 720, (i, c) => ring(300, 432, i) + ring(600, 432, i) + bar(100, 56, 608, c) + bar(688, 56, 608, c)],
    offline: [720, 720, (i, c) => ring(360, 360, i) + bar(-56, -304, 608, c, 'transform="translate(360 360) rotate(45)"')],
    pinned: [560, 800, (i, c) => ring(280, 256, i) + bar(224, 368, 376, c)],
  };
  const sticker = (name, { ink = "currentColor", caret = "var(--caret, #F53B12)" } = {}) => {
    const [w, h, body] = S[name];
    return { w, h, body: body(ink, caret) };
  };
  BIT.stickers = Object.keys(S); BIT.sticker = sticker;
  if (typeof customElements !== "undefined") customElements.define("bit-sticker", class extends HTMLElement {
    connectedCallback() {
      const { w, h, body } = sticker(this.getAttribute("name"));
      this.style.display ||= "inline-block"; this.style.lineHeight = "0";
      this.innerHTML = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w} ${h}" style="height:100%;width:auto;display:block">${body}</svg>`;
    }
  });
})();
