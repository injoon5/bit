// Everything interactive on the mockups. The Astro build keeps these four behaviours (see SPEC.md).

// 1. The header gets its hairline once the page has scrolled.
const header = document.querySelector("[data-header]");
const stuck = () => header?.classList.toggle("is-stuck", scrollY > 8);
addEventListener("scroll", stuck, { passive: true }); stuck();

// 2. Copy buttons: the label blurs out, changes to "Copied", and comes back after 1.6 s.
for (const b of document.querySelectorAll("[data-copy]")) {
  const label = b.querySelector("span"), idle = label.textContent;
  let timer;
  const swap = (text) => { b.classList.add("is-swapping"); setTimeout(() => { label.textContent = text; b.classList.remove("is-swapping"); }, 110); };
  b.addEventListener("click", async () => {
    try { await navigator.clipboard.writeText(b.dataset.copy); } catch {}
    clearTimeout(timer); swap(b.dataset.done); timer = setTimeout(() => swap(idle), 1600);
  });
}

// 3. Table of contents: one caret slides to the section in view.
const toc = document.querySelector("[data-toc]");
if (toc) {
  const links = [...toc.querySelectorAll("a")], mark = toc.querySelector(".toc-mark");
  const here = (a) => { links.forEach(x => x.classList.toggle("is-here", x === a)); mark?.style.setProperty("--y", a.offsetTop + (a.offsetHeight - 15) / 2 + "px"); };
  const io = new IntersectionObserver((entries) => {
    for (const e of entries) if (e.isIntersecting) here(links.find(a => a.hash === "#" + e.target.id));
  }, { rootMargin: "-96px 0px -70% 0px" });
  links.forEach(a => { const s = document.querySelector(a.hash); if (s) io.observe(s); });
}

// 4. The markdown demo. Each line renders its markdown; the line you are on shows its source.
const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
const inline = (s) => esc(s)
  .replace(/`([^`]+)`/g, "<code>$1</code>")
  .replace(/\*\*([^*]+)\*\*/g, "<b>$1</b>")
  .replace(/\*([^*]+)\*/g, "<i>$1</i>")
  .replace(/==([^=]+)==/g, "<mark>$1</mark>");
function render(el) {
  const src = el.dataset.src; let m;
  el.className = "demo-line";
  if ((m = src.match(/^# (.*)/))) { el.classList.add("h"); el.innerHTML = inline(m[1]); }
  else if ((m = src.match(/^- \[( |x)\] (.*)/i))) { const on = m[1] !== " "; if (on) el.classList.add("done"); el.innerHTML = `<span class="box${on ? " on" : ""}" contenteditable="false"></span><span class="txt">${inline(m[2])}</span>`; }
  else if ((m = src.match(/^- (.*)/))) el.innerHTML = `<span class="dot">•</span>${inline(m[1])}`;
  else el.innerHTML = inline(src) || "<br>";
}
for (const demo of document.querySelectorAll("[data-demo]")) {
  const lines = [...demo.querySelectorAll(".demo-line")];
  const first = lines.map(l => l.dataset.src);
  lines.forEach((el, i) => {
    render(el);
    // The checkbox ticks on a click, as in the app, without opening the line.
    el.addEventListener("pointerdown", (e) => {
      if (!e.target.classList?.contains("box") || el.isContentEditable) return;
      e.preventDefault();
      el.dataset.src = el.dataset.src.replace(/^- \[( |x)\]/i, (_, c) => (c === " " ? "- [x]" : "- [ ]"));
      render(el); el.querySelector(".box").classList.add("is-fresh");
    });
    el.addEventListener("focus", () => {
      if (el.isContentEditable) return;
      el.classList.add("is-editing"); el.textContent = el.dataset.src;
      el.contentEditable = "plaintext-only"; if (!el.isContentEditable) el.contentEditable = "true";
      const r = document.createRange(); r.selectNodeContents(el); r.collapse(false);
      const sel = getSelection(); sel.removeAllRanges(); sel.addRange(r);
    });
    el.addEventListener("blur", () => { el.dataset.src = el.textContent.replace(/\n/g, " "); el.contentEditable = "false"; render(el); });
    el.addEventListener("keydown", (e) => {
      if (e.isComposing) return;                      // never interrupt Korean composition
      const go = (d) => { e.preventDefault(); (lines[i + d] ?? el).focus(); if (!lines[i + d]) el.blur(); };
      if (e.key === "Enter" || e.key === "ArrowDown") go(1);
      else if (e.key === "ArrowUp") go(-1);
      else if (e.key === "Escape") el.blur();
    });
  });
  demo.querySelector("[data-demo-reset]")?.addEventListener("click", () => lines.forEach((el, i) => { el.dataset.src = first[i]; render(el); }));
}

// 5. Motion that plays once on scroll. Skipped entirely with reduced motion.
const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
if (!calm && "IntersectionObserver" in window) {
  // Captures rise in as they enter. Only ones that start below the fold are hidden first. The observer's box
  // reaches far above the viewport, so a capture that a jump (an anchor link, End) skips past shows at once.
  const seen = new IntersectionObserver((entries) => {
    for (const e of entries) if (e.isIntersecting) { e.target.classList.add("is-in"); seen.unobserve(e.target); }
  }, { rootMargin: "100000px 0px -12% 0px" });
  for (const el of document.querySelectorAll("[data-reveal]")) {
    if (el.getBoundingClientRect().top > innerHeight) { el.classList.add("reveal"); seen.observe(el); }
  }
}

// 6. The merge figure. Each version's edits light up (0, 180 ms), the cards travel to the centre and become one
// page of the same width (1250 ms), settled by about 1.9 s. It plays once in view;
// Replay (shown at 2.2 s) runs it again. With reduced motion the frames cross-fade.
if ("IntersectionObserver" in window) for (const fig of document.querySelectorAll("[data-merge]")) {
  const [mac, phone] = fig.children, again = fig.parentElement.querySelector(".replay");
  let timers = [];
  const at = (ms, fn) => timers.push(setTimeout(fn, ms));
  const run = (wait) => {
    timers.forEach(clearTimeout); timers = [];
    fig.classList.remove("is-merged"); mac.classList.remove("is-lit"); phone.classList.remove("is-lit");
    again.classList.remove("is-on"); again.disabled = true;
    at(wait, () => mac.classList.add("is-lit")); at(wait + 180, () => phone.classList.add("is-lit"));
    at(wait + 1250, () => fig.classList.add("is-merged"));
    at(wait + 2200, () => { again.disabled = false; again.classList.add("is-on"); });
  };
  fig.classList.add("is-live"); again.hidden = false; again.disabled = true;
  again.addEventListener("click", () => run(560));
  const play = new IntersectionObserver((entries) => {
    if (entries.some(e => e.isIntersecting)) { play.disconnect(); run(0); }
  }, { threshold: 0.6 });
  play.observe(fig);
}
