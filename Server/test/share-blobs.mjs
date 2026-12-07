#!/usr/bin/env node
// Share links and their blobs against `wrangler dev`. Never point it at a deployed Worker: it
// signs in with DEV_AUTH (only `wrangler dev` has it) and writes test shares.
//
//   node test/share-blobs.mjs [http://127.0.0.1:8787]
//
// - A blob the store lacks is reported missing; once uploaded, the next put copies it under the share.
// - A blob already in the store (the sync engine uploaded it) is copied on the first put.
// - `wait: true` keeps the old page while a named blob is missing (no image that 404s); the put
//   after the upload writes the new page. Without `wait` the page is written at once.
// - A file (not an image) is served as a download; an image is not.
// - A blob the page no longer names leaves the share.
// Exits non-zero on the first failure.
import { createHash, randomBytes } from "node:crypto";

const BASE = process.argv[2] ?? "http://127.0.0.1:8787";
if (!/^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?\/?$/.test(BASE)) throw new Error("Only against wrangler dev");

let passed = 0;
function check(cond, what, detail) {
  if (!cond) {
    console.error(`FAIL ${what}`, detail !== undefined ? JSON.stringify(detail).slice(0, 2000) : "");
    process.exit(1);
  }
  passed++;
  console.log(`ok   ${what}`);
}

async function http(method, path, token, body, type = "application/json") {
  const res = await fetch(BASE + path, {
    method, headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), "Content-Type": type },
    body: body === undefined ? undefined : (type === "application/json" ? JSON.stringify(body) : body),
  });
  const buf = Buffer.from(await res.arrayBuffer());
  let json = null;
  try { json = JSON.parse(buf.toString()); } catch {}
  return { status: res.status, json, buf, headers: res.headers };
}

const sign = await http("GET", "/api/auth/device?name=share-test&format=json");
const t = sign.json?.token;
check(typeof t === "string", "signed in (DEV_AUTH)", sign.json);

const blob = () => { const d = randomBytes(30_000); return { d, sha: createHash("sha256").update(d).digest("hex") }; };
const A = blob(), B = blob(), C = blob(), P = blob();
const slug = "test" + randomBytes(6).toString("hex");
const put = (body) => http("PUT", `/api/share/${slug}`, t, { pageId: "p1", ...body });
const page = async () => (await http("GET", `/s/${slug}`)).buf.toString();

// A isn't in the store: missing; uploaded, then copied.
let r = await put({ html: "<p>v1</p>", blobs: [A.sha] });
check(r.status === 200 && r.json?.missing?.[0] === A.sha, "a put without wait reports A missing and writes the page", r.json);
check(await page() === "<p>v1</p>", "v1 is live");
check((await http("PUT", `/api/blobs/${A.sha}`, t, A.d, "image/png")).status === 201, "A uploaded");
r = await put({ html: "<p>v1</p>", blobs: [A.sha] });
check(r.status === 200 && r.json?.missing?.length === 0, "the next put copies A", r.json);
r = await http("GET", `/s/${slug}/b/${A.sha}`);
check(r.status === 200 && r.buf.length === A.d.length && !r.headers.get("content-disposition"), "A served under the share as an image", r.status);

// B is in the store already (the sync engine uploaded it): copied on the first put.
check((await http("PUT", `/api/blobs/${B.sha}`, t, B.d, "image/jpeg")).status === 201, "B uploaded by sync first");
r = await put({ html: "<p>v2</p>", blobs: [A.sha, B.sha], wait: true });
check(r.status === 200 && r.json?.missing?.length === 0, "a put with B: copied, none missing", r.json);
check(await page() === "<p>v2</p>", "v2 is live");

// C added later: with wait, the old page stays until C is uploaded and the page is put again.
r = await put({ html: "<p>v3</p>", blobs: [A.sha, B.sha, C.sha], wait: true });
check(r.status === 202 && r.json?.missing?.length === 1 && r.json.missing[0] === C.sha, "wait: C missing, 202", { status: r.status, json: r.json });
check(await page() === "<p>v2</p>", "the page stays v2 while C is missing (no broken image)");
await http("PUT", `/api/blobs/${C.sha}`, t, C.d, "image/jpeg");
r = await put({ html: "<p>v3</p>", blobs: [A.sha, B.sha, C.sha] });
check(r.status === 200 && r.json?.missing?.length === 0, "the put after the upload", r.json);
check(await page() === "<p>v3</p>", "v3 is live with C");
check((await http("GET", `/s/${slug}/b/${C.sha}`)).status === 200, "C served");

// A file downloads; a blob the page dropped leaves the share.
await http("PUT", `/api/blobs/${P.sha}`, t, P.d, "application/pdf");
r = await put({ html: "<p>v4</p>", blobs: [B.sha, C.sha, P.sha], wait: true });
check(r.status === 200 && r.json?.missing?.length === 0, "v4 with a PDF", r.json);
r = await http("GET", `/s/${slug}/b/${P.sha}`);
check(r.status === 200 && r.headers.get("content-disposition") === "attachment", "the PDF is served as a download", r.headers.get("content-disposition"));
check((await http("GET", `/s/${slug}/b/${A.sha}`)).status === 404, "A, no longer on the page, left the share");

// Off.
check((await http("DELETE", `/api/share/${slug}`, t)).status === 204, "share deleted");
check((await http("GET", `/s/${slug}`)).status === 404, "the page is gone");
console.log(`${passed} passed`);
