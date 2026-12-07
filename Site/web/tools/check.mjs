// Site/design/tools/check.mjs, pointed at the built site (dist/ served as Cloudflare would). Usage: node tools/check.mjs
import { serve } from "./serve.mjs";
const server = await serve(); const base = `http://127.0.0.1:${server.address().port}`;
// Checks the mockups' behaviour in Chromium with motion allowed: the demo, the TOC marker, reveals after a jump, the merge figure.
// Usage: node tools/check.mjs   (prints one line per check; exits 1 if any fails)
import { launch } from "../../design/tools/pw.mjs";
const browser = await launch(); let bad = 0;
const ok = (name, pass, extra = "") => { console.log(`${pass ? "ok  " : "FAIL"} ${name}${extra ? "  " + extra : ""}`); if (!pass) bad++; };
const open = async (file, opts = {}) => { const p = await browser.newPage({ viewport: { width: 1280, height: 800 }, ...opts }); const errs = []; p.on("pageerror", e => errs.push(String(e))); await p.goto(base + "/" + file.replace(/\.html$/, "").replace(/^index$/, "")); await p.waitForTimeout(300); p.errs = errs; return p; };

let p = await open("index.html");
ok("no script errors on home", p.errs.length === 0, p.errs.join("; "));
await p.locator(".demo-line .box").nth(1).click();
ok("checkbox ticks without opening the line", await p.evaluate(() => { const l = document.querySelectorAll(".demo-line")[3]; return l.dataset.src.startsWith("- [x]") && !l.isContentEditable && l.classList.contains("done"); }));
await p.locator(".demo-line").nth(1).click();
ok("a clicked line shows its markdown", (await p.locator(".demo-line").nth(1).textContent()).includes("**7:40**"));
await p.keyboard.type(" ~"); await p.keyboard.press("Escape");
ok("leaving a line renders it", await p.evaluate(() => { const l = document.querySelectorAll(".demo-line")[1]; return !l.isContentEditable && !!l.querySelector("b") && l.dataset.src.includes(" ~"); }));
await p.locator("[data-demo-reset]").click();
ok("reset restores the lines", await p.evaluate(() => document.querySelectorAll(".demo-line")[3].dataset.src.startsWith("- [ ]")));
const hidden = await p.evaluate(() => document.querySelectorAll(".reveal:not(.is-in)").length);
await p.evaluate(() => scrollTo(0, document.body.scrollHeight)); await p.waitForTimeout(900);
ok("a jump to the end leaves no hidden capture", await p.evaluate(() => [...document.querySelectorAll(".reveal")].every(e => getComputedStyle(e).opacity === "1")), `(${hidden} were waiting)`);
await p.close();

p = await open("self-host.html");
const y0 = await p.evaluate(() => getComputedStyle(document.querySelector(".toc-mark")).transform);
await p.evaluate(() => document.querySelector("#limits").scrollIntoView()); await p.waitForTimeout(500);
ok("TOC marker moves to the section in view", await p.evaluate((y0) => getComputedStyle(document.querySelector(".toc-mark")).transform !== y0 && document.querySelector(".toc a.is-here").hash === "#limits", y0));
await p.close();

p = await open("features.html");
const merged = () => p.evaluate(() => { const f = document.querySelector("[data-merge]"); const o = (s) => +getComputedStyle(f.querySelector(s)).opacity; return f.classList.contains("is-merged") && o(".merged") === 1 && o("[data-side=mac]") === 0 && o("[data-side=phone]") === 0; });
ok("merge figure waits with two versions", await p.evaluate(() => { const f = document.querySelector("[data-merge]"); return f.classList.contains("is-live") && !f.classList.contains("is-merged") && +getComputedStyle(f.querySelector(".merged")).opacity === 0; }));
await p.evaluate(() => document.querySelector("#merge").scrollIntoView({ block: "center" })); await p.waitForTimeout(2800);
ok("merge figure ends as one page", await merged());
await p.click(".replay"); await p.waitForTimeout(3600);
ok("replay runs it again", await merged());
ok("merged page: Mac's paragraph, iPhone's paragraph, the newer field", await p.evaluate(() => { const d = (s) => [...document.querySelectorAll(`[data-merge] ${s} p`)].map(e => e.textContent); const [a, b, c] = [d("[data-side=mac]"), d("[data-side=phone]"), d(".merged")]; return c[1] === b[1] && c[2] === a[2] && c[3] === b[3]; }));
await p.close();

p = await open("features.html", { reducedMotion: "reduce" });
await p.evaluate(() => document.querySelector("#merge").scrollIntoView({ block: "center" })); await p.waitForTimeout(2800);
ok("reduced motion: nothing hidden, figure ends merged without moving", await p.evaluate(() => !document.querySelector(".reveal") && getComputedStyle(document.querySelector("[data-merge] [data-side=mac]")).transform === "none") && await merged());
await p.close();
server.close();
await browser.close(); process.exit(bad ? 1 : 0);
