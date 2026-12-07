// The mockup pages. Each function takes a copy object (en.mjs / ko.mjs) and returns a whole HTML page.
const GH = "https://github.com/injoon5/bit";
const DMG = GH + "/releases/latest/download/bit.dmg";
const DEPLOY = "https://deploy.workers.cloudflare.com/?url=" + GH + "/tree/main/Server";

const wordmark = `<svg viewBox="0 0 872 608" role="img" aria-label="bit"><path fill-rule="evenodd" fill="currentColor" d="M42 253.379A200 200 0 1 1 42 498.621ZM84 376A116 116 0 1 0 316 376A116 116 0 1 0 84 376Z"/><rect x="478" y="176" width="84" height="400" rx="42" fill="currentColor"/><circle cx="520" cy="56" r="48" fill="currentColor"/><path d="M714 114V438A96 96 0 0 0 810 534H830" fill="none" stroke="currentColor" stroke-width="84" stroke-linecap="round"/><path d="M664 212H796" fill="none" stroke="currentColor" stroke-width="72" stroke-linecap="round"/><rect width="84" height="608" rx="42" fill="var(--color-caret)"/></svg>`;
const iconDown = `<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 2.5v8.2M4.4 7.4 8 11l3.6-3.6M3 13.5h10"/></svg>`;
const iconArrow = `<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 8h9.5M8.8 4.2 12.6 8l-3.8 3.8"/></svg>`;
const iconMenu = `<svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" aria-hidden="true"><path d="M3.5 7h13M3.5 13h13"/></svg>`;

const routes = { home: "index", features: "features", download: "download", selfhost: "self-host", changelog: "changelog", privacy: "privacy" };

function shell(t, key, body, { title, description }) {
  const rel = t.base ? "../" : "";            // from pages/ko/ back to pages/
  const href = (k) => `${routes[k]}.html`;
  const cur = (k) => (k === key ? ' aria-current="page"' : "");
  const otherHref = `${t.other.href}${routes[key] ?? "index"}.html`;
  const nav = ["features", "download", "selfhost", "changelog"].map(k => `<a href="${href(k)}"${cur(k)}>${t.nav[k]}</a>`).join("");
  return `<!doctype html>
<html lang="${t.lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="light dark">
<meta name="theme-color" content="#F8F7F5" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#121112" media="(prefers-color-scheme: dark)">
<title>${title}</title>
<meta name="description" content="${description ?? ""}">
<link rel="stylesheet" href="${rel}site.css">
</head>
<body>
<a class="sr" href="#main">Skip to content</a>
<header class="site-header" data-header>
  <div class="wrap">
    <a class="brand" href="index.html" aria-label="${t.nav.home}">${wordmark}</a>
    <nav class="nav" aria-label="Site">${nav}<a class="ext" href="${GH}">${t.nav.github}</a></nav>
    <div class="header-end">
      <a class="lang" href="${otherHref}" lang="${t.lang === "en" ? "ko" : "en"}">${t.other.label}</a>
      ${key === "download" ? "" : `<a class="btn btn-sm" href="download.html">${t.nav.download}</a>`}
      <details class="menu">
        <summary aria-label="${t.nav.menu}">${iconMenu}</summary>
        <div class="menu-panel">
          ${["features", "download", "selfhost", "changelog", "privacy"].map(k => `<a href="${href(k)}"${cur(k)}>${t.nav[k]}</a>`).join("")}
          <a href="${GH}">${t.nav.github}</a><hr>
          <a href="${otherHref}" lang="${t.lang === "en" ? "ko" : "en"}">${t.other.label}</a>
        </div>
      </details>
    </div>
  </div>
</header>
<main id="main">
${body}
</main>
<footer class="site-footer">
  <div class="wrap">
    <a class="brand" href="index.html" aria-label="${t.nav.home}">${wordmark}</a>
    <ul class="foot-links">
      ${["features", "download", "selfhost", "changelog", "privacy"].map(k => `<li><a href="${href(k)}">${t.nav[k]}</a></li>`).join("")}
      <li><a class="ext" href="${GH}">${t.footer.source}</a></li>
    </ul>
    <div class="foot-lang" role="group" aria-label="Language">
      <a href="${t.lang === "en" ? "#" : otherHref}" lang="en"${t.lang === "en" ? ' aria-current="true"' : ""}>${t.footer.english}</a>
      <a href="${t.lang === "ko" ? "#" : otherHref}" lang="ko"${t.lang === "ko" ? ' aria-current="true"' : ""}>${t.footer.korean}</a>
    </div>
    <p class="foot-meta caption">${t.footer.license} ${t.footer.marks}</p>
  </div>
</footer>
<script src="${rel}site.js" defer></script>
</body>
</html>
`;
}

const shots = (t) => (t.base ? "../../shots/" : "../shots/");
// A real capture, light and dark by the system setting.
const pic = (t, name, alt, w, h, { eager = false, ext = "png" } = {}) =>
  `<picture><source srcset="${shots(t)}${name}-dark.${ext}" media="(prefers-color-scheme: dark)"><img src="${shots(t)}${name}-light.${ext}" alt="${alt}" width="${w}" height="${h}"${eager ? "" : ' loading="lazy"'} decoding="async"></picture>`;
const code = (t, lines, { copy = true, plain } = {}) => {
  const text = plain ?? lines.map(l => (Array.isArray(l) ? (l[0] === "$" ? l[1] : "") : l)).filter(Boolean).join("\n");
  const html = lines.map(l => !Array.isArray(l) ? esc(l).replace(/(\s+#.*)$/, '<span class="c">$1</span>') : l[0] === "c" ? `<span class="c">${esc(l[1])}</span>` : `<span class="p">$ </span>${esc(l[1])}`).join("\n");
  return `<div class="code${copy ? " has-copy" : ""}"><pre><code>${html}</code></pre>${copy ? `<button class="copy" type="button" data-copy="${esc(text)}" data-done="${t.copy.copied}"><span>${t.copy.copy}</span></button>` : ""}</div>`;
};
const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
const steps = (list) => `<ol class="steps">${list.map(([b, p, extra]) => `<li><b>${b}</b>${p ? " " + p : ""}${extra ?? ""}</li>`).join("")}</ol>`;
const ul = (list) => `<ul>${list.map(x => `<li>${x}</li>`).join("")}</ul>`;
const slug = (i) => `s${i + 1}`;
const toc = (items) => `<ul class="toc" data-toc><li class="toc-mark" aria-hidden="true"></li>${items.map((x, i) => `<li><a href="#${slug(i)}"${i === 0 ? ' class="is-here"' : ""}>${x}</a></li>`).join("")}</ul>`;

// The "Get bit" rows close both the home page and the features page.
const getRows = (t) => { const g = t.home.get; return `
<section class="section" id="get">
  <div class="wrap">
    <h2 class="title">${g.h}</h2>
    <div class="get">
      <div class="get-row"><h3 class="heading">${g.mac[0]}</h3><p>${g.mac[1]}</p><a class="btn" href="${DMG}">${iconDown}${g.mac[2]}</a></div>
      <div class="get-row"><h3 class="heading">${g.phone[0]}</h3><p>${g.phone[1]}</p><a class="btn btn-quiet" href="download.html#s2">${g.phone[2]}</a></div>
      <div class="get-row"><h3 class="heading">${g.server[0]}</h3><p>${g.server[1]}</p><a class="btn btn-quiet" href="self-host.html">${g.server[2]}</a></div>
    </div>
  </div>
</section>`; };

function home(t) {
  const h = t.home;
  const body = `
<section class="hero">
  <div class="wrap">
    <div class="hero-text">
      <h1 class="display"><span class="hash" aria-hidden="true">#</span>${h.h1}<span class="caret" aria-hidden="true"></span></h1>
      <p class="lead">${h.lead}</p>
      <div class="btn-row">
        <a class="btn" href="${DMG}">${iconDown}${h.ctaMac}</a>
        <a class="btn btn-quiet" href="download.html#s2">${h.ctaPhone}</a>
      </div>
      <p class="hero-note caption">${h.note}</p>
    </div>
    <figure class="hero-media stage stage-hero">
      <div class="window">${pic(t, t.shots.hero, h.heroAlt, 2240, 1520, { eager: true })}</div>
    </figure>
  </div>
</section>

<section class="section" id="writing">
  <div class="wrap">
    <div class="split">
      <div class="a section-head">
        <h2 class="title">${h.write.h}</h2>
        <p class="lead">${h.write.p}</p>
      </div>
      <figure class="b">
        <div class="demo" data-demo role="group" aria-label="${h.write.demoLabel}">
          <div class="demo-lines">${h.write.demoLines.map(l => `<div class="demo-line" tabindex="0" spellcheck="false" data-src="${esc(l)}"></div>`).join("")}</div>
          <div class="demo-foot"><p class="caption">${h.write.demoCaption}</p><button class="demo-reset" type="button" data-demo-reset>${h.write.demoReset}</button></div>
        </div>
      </figure>
    </div>
  </div>
</section>

<section class="section" id="native">
  <div class="wrap">
    <div class="split">
      <div class="a section-head">
        <h2 class="title">${h.native.h}</h2>
        <p class="lead">${h.native.p}</p>
        <ul class="facts">${h.native.facts.map(([a, b]) => `<li><b>${a}</b><span>${b}</span></li>`).join("")}</ul>
      </div>
      <figure class="b stage stage-phone stage-native" data-reveal><div class="phone">${pic(t, "iphone-library", h.native.alt, 1206, 2622)}</div></figure>
    </div>
  </div>
</section>

<section class="section" id="sync">
  <div class="wrap">
    <h2 class="title">${h.sync.h}</h2>
    <figure class="duo-stage" data-reveal>
      <div class="duo">
        <div class="window">${pic(t, "mac-reading", h.sync.macAlt, 2240, 1520)}</div>
        <div class="phone">${pic(t, "iphone-reading", h.sync.phoneAlt, 1206, 2622)}</div>
      </div>
    </figure>
    <div class="modes">
      <div class="mode">
        <h3 class="heading">${h.sync.local.h}</h3>
        <p>${h.sync.local.p}</p>
      </div>
      <div class="mode">
        <h3 class="heading">${h.sync.hosted.h}</h3>
        <p>${h.sync.hosted.p} <a class="link" href="self-host.html">${h.sync.hosted.link}</a></p>
      </div>
    </div>
  </div>
</section>

<section class="section">
  <div class="wrap pair">
    <div class="block" id="today">
      <h2 class="title">${h.today.h}</h2>
      <p class="lead">${h.today.p}</p>
      <figure class="media stage stage-phone" data-reveal><div class="phone">${pic(t, "iphone-today", h.today.alt, 1206, 2622)}</div></figure>
    </div>
    <div class="block" id="korean">
      <h2 class="title">${h.korean.h}</h2>
      <p class="lead">${h.korean.p}</p>
      <figure class="media crop crop-find" data-reveal>${pic(t, "crops/find", h.korean.alt, 1550, 1010)}</figure>
    </div>
  </div>
</section>

<section class="section" id="more">
  <div class="wrap">
    <div class="more-head"><h2 class="title">${h.more.h}</h2><a class="link" href="features.html">${h.more.link}</a></div>
    <ul class="index">${h.more.items.map(([label, id]) => `<li><a href="features.html#${id}"><span>${label}</span>${iconArrow}</a></li>`).join("")}</ul>
  </div>
</section>

<section class="section" id="not">
  <div class="wrap">
    <h2 class="title">${h.nots.h}</h2>
    <ul class="nots">${h.nots.items.map(([a, b]) => `<li><b>${a}</b><span>${b}</span></li>`).join("")}</ul>
  </div>
</section>
${getRows(t)}`;
  return shell(t, "home", body, h);
}

function features(t) {
  const f = t.features;
  const m = f.merge.fig;
  const body = `
<div class="wrap">
  <header class="doc-head"><h1 class="display">${f.h1}</h1></header>
</div>

<section class="section first" id="editor">
  <div class="wrap">
    <div class="section-head">
      <h2 class="title">${f.editor.h}</h2>
      <p class="lead">${f.editor.p}</p>
    </div>
    <figure class="window shot" data-reveal>${pic(t, "mac-tables", f.editor.alt, 2240, 1520)}</figure>
  </div>
</section>

<section class="section" id="collections">
  <div class="wrap">
    <div class="section-head">
      <h2 class="title">${f.collections.h}</h2>
      <p class="lead">${f.collections.p}</p>
    </div>
    <figure class="window shot" data-reveal>${pic(t, "mac-winter", f.collections.alt, 2240, 1520)}</figure>
  </div>
</section>

<section class="section" id="merge">
  <div class="wrap">
    <div class="split">
      <div class="a section-head">
        <h2 class="title">${f.merge.h}</h2>
        <p class="lead">${f.merge.p}</p>
      </div>
      <figure class="b wide">
        <div class="merge stage" data-merge>
          <div class="merge-doc" data-side="mac"><span class="caption who">${m.mac}</span><p class="doc-title">${m.title}</p><p class="doc-field"><span class="k">${m.field}</span><span class="v new">${m.s1}</span><span class="t">${m.t1}</span></p><p class="new"><span>${m.l2b}</span></p><p>${m.l3}</p></div>
          <div class="merge-doc" data-side="phone"><span class="caption who">${m.phone}</span><p class="doc-title">${m.title}</p><p class="doc-field"><span class="k">${m.field}</span><span class="v new">${m.s2}</span><span class="t">${m.t2}</span></p><p>${m.l2}</p><p class="new"><span>${m.l3b}</span></p></div>
          <div class="merge-doc merged"><span class="caption who">${m.after}</span><p class="doc-title">${m.title}</p><p class="doc-field"><span class="k">${m.field}</span><span class="v new from-phone">${m.s2}</span><span class="t">${m.t2}</span></p><p class="new"><span>${m.l2b}</span></p><p class="new"><span class="from-phone">${m.l3b}</span></p></div>
        </div>
        <button class="replay" type="button" hidden>${m.replay}</button>
      </figure>
    </div>
  </div>
</section>

<section class="section">
  <div class="wrap pair even">
    <div class="block" id="share">
      <h2 class="title">${f.share.h}</h2>
      <p class="lead">${f.share.p}</p>
      <figure class="media" data-reveal>
        <div class="stage stage-sheet"><div class="browser"><div class="browser-bar" aria-hidden="true"><i></i><i></i><i></i><span>${t.shots.shareUrl}</span></div>${pic(t, t.shots.share, f.share.alt, 1200, 1520)}</div></div>
        <figcaption class="caption">${f.share.caption}</figcaption>
      </figure>
    </div>
    <div class="block" id="print">
      <h2 class="title">${f.print.h}</h2>
      <p class="lead">${f.print.p}</p>
      <figure class="media" data-reveal>
        <div class="stage stage-sheet paper"><img src="${shots(t)}print/${t.shots.sheet}.png" alt="${f.print.alt}" width="1414" height="2000" loading="lazy" decoding="async"></div>
        <figcaption class="caption">${f.print.caption}</figcaption>
      </figure>
    </div>
  </div>
</section>

<section class="section" id="agents">
  <div class="wrap">
    <div class="split">
      <div class="a section-head">
        <h2 class="title">${f.agents.h}</h2>
        <p class="lead">${f.agents.p}</p>
        <p class="muted" style="margin-top:16px">${f.agents.importP}</p>
      </div>
      <div class="b">
        ${code(t, f.agents.term, { copy: false })}
      </div>
    </div>
  </div>
</section>
${getRows(t)}`;
  return shell(t, "features", body, f);
}

const doc = (t, key, d, sections) => shell(t, key, `
<div class="wrap">
  <header class="doc-head"><h1 class="display">${d.h1}</h1>${d.lead ? `<p class="lead">${d.lead}</p>` : ""}</header>
  <div class="doc">
    ${toc(d.toc)}
    <div class="prose">${sections.map((s, i) => `<section id="${slug(i)}">${s}</section>`).join("\n")}</div>
  </div>
</div>`, d);

function download(t) {
  const d = t.download;
  return doc(t, "download", d, [
    `<h2>${d.mac.h}</h2>
     <div class="btn-row" ><a class="btn" href="${DMG}">${iconDown}${d.mac.button}</a></div>
     <p class="caption meta nums">${d.mac.meta}</p>
     <p style="margin-top:28px">${d.mac.p}</p>
     ${steps(d.mac.steps)}
     <h3>${d.mac.whyH}</h3><p>${d.mac.why}</p>
     <h3>${d.mac.updH}</h3><p>${d.mac.upd}</p>`,
    `<h2>${d.phone.h}</h2>
     <div class="note"><p>${d.phone.note}</p></div>
     <h3>${d.phone.sideH}</h3><p>${d.phone.sideP}</p>
     ${steps(d.phone.sideSteps.map((s, i) => i === 1 ? [...s, `<div class="field"><span>${d.phone.source}</span><button class="copy" type="button" data-copy="${d.phone.source}" data-done="${t.copy.copied}"><span>${t.copy.copy}</span></button></div>`] : s))}
     <p class="muted small">${d.phone.sideLimit}</p>
     <p class="muted small" style="margin-top:8px">${d.phone.ipa}</p>
     <h3>${d.phone.xcodeH}</h3><p>${d.phone.xcodeP}</p>`,
    `<h2>${d.source.h}</h2>
     <p>${d.source.p}</p>
     ${code(t, d.source.code)}
     <p>${d.source.p2}</p>
     ${code(t, d.source.code2, { copy: false })}`,
  ]);
}

function selfhost(t) {
  const d = t.selfhost;
  const rel = t.base ? "../" : "";
  return doc(t, "selfhost", d, [
    `<h2>${d.deploy.h}</h2>
     <p>${d.deploy.p}</p>
     <div class="btn-row" style="margin-top:22px"><a class="deploy" href="${DEPLOY}"><img src="${rel}deploy-button.svg" alt="${d.deploy.alt}" width="184" height="39"></a></div>
     <p style="margin-top:22px">${d.deploy.p2}</p>${ul(d.deploy.li)}`,
    `<h2>${d.connect.h}</h2>${steps(d.connect.steps)}<p>${d.connect.p}</p>`,
    `<h2>${d.pair.h}</h2><p>${d.pair.p}</p>`,
    `<h2>${d.limits.h}</h2><p>${d.limits.p}</p>
     <div class="table"><table><thead><tr>${d.limits.head.map((x, i) => `<th${i === 1 ? ' class="n"' : ""}>${x}</th>`).join("")}</tr></thead><tbody>${d.limits.rows.map(r => `<tr><td>${r[0]}</td><td class="n">${r[1]}</td><td class="muted">${r[2]}</td></tr>`).join("")}</tbody></table></div>
     <p>${d.limits.p2}</p>
     <h3>${d.limits.backH}</h3><p>${d.limits.back}</p>`,
    `<h2>${d.update.h}</h2><p>${d.update.p}</p>${steps(d.update.steps)}
     <h3 id="protocol">${d.update.verH}</h3><p>${d.update.ver}</p>
     <h3>${d.update.domH}</h3><p>${d.update.dom}</p>`,
    `<h2>${d.standalone.h}</h2><p>${d.standalone.p}</p>${code(t, d.standalone.code)}${ul(d.standalone.li)}`,
  ]);
}

function privacy(t) {
  const d = t.privacy;
  return doc(t, "privacy", d, [
    `<h2>${d.stored.h}</h2>
     <div class="table" style="margin-top:20px"><table><thead><tr>${d.stored.head.map(x => `<th>${x}</th>`).join("")}</tr></thead><tbody>${d.stored.rows.map(r => `<tr><td>${r[0]}</td><td class="muted">${r[1]}</td><td class="muted" style="white-space:nowrap">${r[2]}</td></tr>`).join("")}</tbody></table></div>
     <p>${d.stored.p}</p>`,
    `<h2>${d.read.h}</h2>${ul(d.read.li)}<p>${d.read.p}</p>`,
    `<h2>${d.contact.h}</h2>${ul(d.contact.li)}<p>${d.contact.p}</p>`,
    `<h2>${d.del.h}</h2>${ul(d.del.li)}`,
    `<h2>${d.web.h}</h2><p>${d.web.p}</p><p class="caption" style="margin-top:28px">${d.updated}</p>`,
  ]);
}

function changelog(t) {
  const d = t.changelog;
  const body = `
<div class="wrap">
  <header class="doc-head"><h1 class="display">${d.h1}</h1></header>
  <div class="log">
    ${d.releases.map((r, i) => `<article class="release" id="v${r.v}">
      <div class="when"><h2 class="ver">${r.v}</h2><time class="caption nums" datetime="${r.date}">${r.human}</time></div>
      <div>
        ${r.needs ? `<div class="note small" style="margin-bottom:20px"><p>${r.needs} <a class="link" href="self-host.html#s5">${d.howUpdate}</a></p></div>` : ""}
        ${r.sections.map(([name, items]) => `<h3>${name}</h3>${ul(items)}`).join("")}
        ${i === 0 ? `<div class="btn-row"><a class="btn btn-sm" href="${DMG}">${iconDown}${d.get}</a><a class="link small ext" href="${GH}/releases/tag/v${r.v}" style="margin-left:8px">${d.notes}</a></div>` : `<p class="small" style="margin-top:20px"><a class="link ext muted" href="${GH}/releases/tag/v${r.v}">${d.notes}</a></p>`}
      </div>
    </article>`).join("\n")}
  </div>
</div>`;
  return shell(t, "changelog", body, d);
}

function lost(t) {
  const d = t.lost;
  return shell(t, "lost", `
<div class="wrap lost">
  <svg viewBox="0 0 400 608" aria-hidden="true"><circle class="ring" cx="200" cy="376" r="144"/><rect class="stem" width="112" height="608" rx="56"/></svg>
  <h1 class="display">${d.h1}</h1>
  <div class="btn-row"><a class="btn" href="index.html">${d.home}</a><a class="btn btn-quiet" href="download.html">${d.download}</a></div>
</div>`, { title: d.title + " · bit" });
}

export const pages = { index: home, features, download, "self-host": selfhost, privacy, changelog, "404": lost };

// The page a self-hosted server shows at /. It ships inside the Worker, so it is
// one self-contained file with system fonts, like Branding/share/not-found.html.
export function serverPage(en, setup) {
  const s = en.server;
  return `<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex, nofollow">
<meta name="color-scheme" content="light dark">
<meta name="theme-color" content="#F8F7F5" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#121112" media="(prefers-color-scheme: dark)">
<title>${s.title}</title>
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
<style>
:root { --ink: #1B1B1F; --ink-2: #6B6B72; --paper: #F8F7F5; --surface: #FFFFFF; --sunk: #EFEDE9; --line: #E6E4E0; --caret: #F53B12; }
@media (prefers-color-scheme: dark) { :root { --ink: #F0F0F2; --ink-2: #9A9AA0; --paper: #121112; --surface: #1C1B1C; --sunk: #1F1E20; --line: #2C2B2D; --caret: #FF5A2B; } }
* { box-sizing: border-box; margin: 0; }
html { height: 100%; -webkit-text-size-adjust: 100%; }
body { min-height: 100%; display: grid; grid-template-rows: 1fr auto; justify-items: center; background: var(--paper); color: var(--ink);
  font: 17px/1.5 system-ui, -apple-system, "Apple SD Gothic Neo", "Pretendard", "Noto Sans KR", "Malgun Gothic", sans-serif; -webkit-font-smoothing: antialiased;
  padding: 24px max(24px, env(safe-area-inset-right)) max(28px, env(safe-area-inset-bottom)) max(24px, env(safe-area-inset-left)); }
main { align-self: center; width: 100%; max-width: 27em; padding-bottom: 5vh; }
.mark { height: 64px; width: auto; display: block; margin-bottom: 28px; }
h1 { font-size: 26px; line-height: 1.2; font-weight: 700; letter-spacing: -.016em; }
p { color: var(--ink-2); margin-top: 8px; text-wrap: pretty; }
h2 { font-size: 15px; font-weight: 650; margin-top: 30px; }
.field { display: flex; align-items: center; gap: 8px; margin-top: 12px; padding: 8px 8px 8px 16px; background: var(--surface); border: 1px solid var(--line); border-radius: 12px; }
.field output { flex: 1; min-width: 0; font: 14px/1.4 ui-monospace, "SF Mono", Menlo, monospace; word-break: break-all; color: var(--ink); }
.field.code output { font-size: 24px; font-weight: 600; letter-spacing: .08em; font-variant-numeric: tabular-nums; padding: 6px 0; }
button { flex: none; min-width: 62px; height: 36px; padding: 0 12px; border: 0; border-radius: 9px; background: var(--sunk); color: var(--ink); font: 600 14px/1 system-ui, -apple-system, sans-serif; cursor: pointer; box-shadow: inset 0 0 0 1px var(--line); transition: transform .14s cubic-bezier(.23,1,.32,1); }
button:active { transform: scale(.97); }
:focus-visible { outline: 2px solid var(--caret); outline-offset: 2px; }
.ko { margin-top: 30px; padding-top: 22px; border-top: 1px solid var(--line); word-break: keep-all; font-size: 16px; line-height: 1.65; }
.ko b { color: var(--ink); font-weight: 650; }
footer a { display: inline-flex; align-items: center; gap: 10px; padding: 10px 14px; border-radius: 10px; color: var(--ink-2); font-size: 14px; text-decoration: none; }
footer svg { height: 18px; width: auto; color: var(--ink); }
</style>
<body>
<main>
  <!-- The in-sync sticker: b meets d. -->
  <svg class="mark" viewBox="100 56 700 608" aria-hidden="true"><path fill-rule="evenodd" fill="currentColor" d="M100 432A200 200 0 1 0 500 432A200 200 0 1 0 100 432ZM212 432A88 88 0 1 0 388 432A88 88 0 1 0 212 432Z"/><path fill-rule="evenodd" fill="currentColor" d="M400 432A200 200 0 1 0 800 432A200 200 0 1 0 400 432ZM512 432A88 88 0 1 0 688 432A88 88 0 1 0 512 432Z"/><rect x="100" y="56" width="112" height="608" rx="56" fill="var(--caret)"/><rect x="688" y="56" width="112" height="608" rx="56" fill="var(--caret)"/></svg>
  <h1>${s.h1}</h1>
  ${setup ? `<h2>${s.setupH}</h2>
  <div class="field code"><output id="code">7Q4K-M2XD-9TPA</output><button type="button" data-copy="code">Copy</button></div>
  <p>${s.setup}</p>
  <h2>Server address</h2>
  <div class="field"><output id="host">https://bit-server.you.workers.dev</output><button type="button" data-copy="host">Copy</button></div>
  <p class="ko" lang="ko"><b>${s.koH1}</b><br>${s.koSetup}</p>` : `<p>${s.p}</p>
  <h2>${s.connectH}</h2>
  <p style="margin-top:4px">${s.connect}</p>
  <div class="field"><output id="host">https://bit-server.you.workers.dev</output><button type="button" data-copy="host">Copy</button></div>
  <p class="ko" lang="ko"><b>${s.koH1}</b><br>${s.koP}</p>`}
</main>
<footer><a href="https://bit.injoon5.com">
  <svg viewBox="0 0 872 608" role="img" aria-label="bit"><path fill-rule="evenodd" fill="currentColor" d="M42 253.379A200 200 0 1 1 42 498.621ZM84 376A116 116 0 1 0 316 376A116 116 0 1 0 84 376Z"/><rect x="478" y="176" width="84" height="400" rx="42" fill="currentColor"/><circle cx="520" cy="56" r="48" fill="currentColor"/><path d="M714 114V438A96 96 0 0 0 810 534H830" fill="none" stroke="currentColor" stroke-width="84" stroke-linecap="round"/><path d="M664 212H796" fill="none" stroke="currentColor" stroke-width="72" stroke-linecap="round"/><rect width="84" height="608" rx="42" fill="var(--caret)"/></svg>
  ${s.about}: bit.injoon5.com</a></footer>
<script>
// The address shown is the one this page was opened at.
if (location.protocol.startsWith("http")) document.getElementById("host").textContent = location.origin;
for (const b of document.querySelectorAll("[data-copy]")) b.addEventListener("click", async () => {
  await navigator.clipboard.writeText(document.getElementById(b.dataset.copy).textContent);
  b.textContent = "Copied"; setTimeout(() => (b.textContent = "Copy"), 1600);
});
</script>
</body>
</html>
`;
}
