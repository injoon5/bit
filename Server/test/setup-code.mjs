#!/usr/bin/env node
// Setup-code mode (no Access, no DEV_AUTH) against a fresh `wrangler dev`: tools/server-test.sh runs
// every test/setup-*.mjs on its own throwaway instance with empty vars. Never point it at a deployed Worker.
//
//   node test/setup-code.mjs http://127.0.0.1:8872
//
// - The root page shows the same setup code on every visit until one is redeemed; then "This is a bit server".
// - Redeeming a setup code (any case, with or without dashes) at /api/redeem claims the
//   server: a device token and a recovery code; the code stops working. `request` is required;
//   /api/auth/redeem is no redeem route.
// - A redeem that isn't application/json gets 415 and counts as no failure.
// - Add Device: a pairing code works once; a removed device's token stops at once: its socket closes, its
//   blob, share and agent requests fail, and the agent tokens it made stop.
// - The recovery code signs a device in once and is replaced by a new one; a device can mint a new one.
// - A retry with the same `request` nonce gets the same reply; another nonce gets 403.
// - Health reports the protocol, the auth mode and `claimed`; /api/vault the database size.
// - Wrong codes are rate-limited per address (IPv6 per /64) and for the whole vault.
// Exits non-zero on the first failure.

import { openSocket } from "./lib/ws.mjs";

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

async function http(method, path, { token, body, headers = {} } = {}) {
  const res = await fetch(BASE + path, {
    method,
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(body !== undefined ? { "Content-Type": "application/json" } : {}), ...headers },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch {}
  return { status: res.status, json, text, headers: res.headers };
}

const nonce16 = () => "t-" + crypto.randomUUID().replace(/-/g, "");
const redeem = (code, name, headers, request = nonce16()) => http("POST", "/api/redeem", { body: { code, name, request }, headers });
const codeOf = (html) => html.match(/<output id="code">([^<]*)<\/output>/)?.[1];

let health = await http("GET", "/api/health");
if (health.json?.auth !== "setup" || health.json?.claimed) {
  console.log("skipped: not a fresh setup-code server (run through tools/server-test.sh)");
  process.exit(0);
}
check(health.json.protocol >= 2 && !("features" in health.json), "health: protocol 2, no feature list", health.json);

// The root page: a setup code, new on each visit, never cached.
const first = await http("GET", "/");
const A = codeOf(first.text);
check(first.status === 200 && /^[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4}$/.test(A ?? ""), "the root page shows a setup code", first.text.slice(0, 200));
check(first.headers.get("cache-control") === "no-store", "never cached");
check(first.text.includes(new URL(BASE).origin) && !first.text.includes("{{"), "the address is filled in");
const visits = new Set();
for (let i = 0; i < 10; i++) visits.add(codeOf((await http("GET", "/")).text));
check(visits.size === 1 && visits.has(A), "ten more visits show the same code", [...visits]);
check((await http("GET", "/api/auth/device?name=x&format=json")).status === 403, "no Access sign-in in setup-code mode");

// Only JSON: a form or text/plain post (no preflight) gets 415 and spends no failures.
const plain = (path) => fetch(BASE + path, { method: "POST", headers: { "Content-Type": "text/plain", "CF-Connecting-IP": "198.51.100.9" },
  body: JSON.stringify({ code: "AAAA-AAAA-AAAA", name: "x" }) });
for (let i = 0; i < 12; i++) {
  const res = await plain("/api/redeem");
  if (res.status !== 415) check(false, "a text/plain redeem gets 415", { status: res.status, body: await res.text() });
}
check(true, "a text/plain redeem gets 415");
let r = await http("POST", "/api/redeem", { body: { code: "AAAA-AAAA-AAAA", name: "x", request: "short" } });
check(r.status === 400 && r.json?.error, "a malformed request nonce is refused", r.json);
r = await http("POST", "/api/redeem", { body: { code: "AAAA-AAAA-AAAA", name: "x" } });
check(r.status === 400 && r.json?.error, "a redeem without a request nonce is refused", r.json);

// A wrong code; then the first code, typed loosely.
r = await redeem("AAAA-AAAA-AAAA", "Mac");
check(r.status === 403 && r.json?.error, "a wrong code is refused", r.json);
r = await redeem(A.toLowerCase().replace(/-/g, " "), "Mac");
check(r.status === 200 && r.json?.token && r.json?.device && /^([0-9A-Z]{4}-){5}[0-9A-Z]{4}$/.test(r.json?.recovery ?? ""),
  "the setup code gives a token and a recovery code", r.json);
const mac = r.json;
health = await http("GET", "/api/health");
check(health.json?.claimed === true, "health: claimed");
const after = await http("GET", "/");
check(after.status === 200 && !codeOf(after.text) && after.text.includes("This is a bit server"), "the root page no longer shows a code");
check((await redeem(A, "Again")).status === 403, "a setup code works once");
r = await http("POST", "/api/auth/redeem", { body: { code: A, name: "Again", request: nonce16() } });
check(r.status !== 200 && r.status !== 403, "/api/auth/redeem is no redeem route", r.status);

let devices = await http("GET", "/api/devices", { token: mac.token });
check(devices.status === 200 && devices.json.devices.length === 1 && devices.json.current === mac.device, "the token works", devices.json);

// Add Device: a pairing code, once.
const pair = await http("POST", "/api/pair", { token: mac.token });
check(pair.status === 201 && /^([0-9A-Z]{4}-){3}[0-9A-Z]{4}$/.test(pair.json?.code ?? "") && pair.json.expiresAt > Date.now(), "a pairing code", pair.json);
check((await http("POST", "/api/pair")).status === 401, "pairing needs a device token");
r = await redeem(pair.json.code, "iPhone");
check(r.status === 200 && r.json?.token && !r.json.recovery, "the pairing code gives a token (no recovery code)", r.json);
const phone = r.json;
check((await redeem(pair.json.code, "iPhone 2")).status === 403, "a pairing code works once");
devices = await http("GET", "/api/devices", { token: phone.token });
check(devices.json?.devices.length === 2 && devices.json.current === phone.device, "two devices", devices.json);

// Remove: the token stops at once, and so do its socket, its pairing codes and the agent tokens it made.
const unused = await http("POST", "/api/pair", { token: phone.token });
const agent = await http("POST", "/api/agents", { token: phone.token, body: { name: "Phone agent", scope: "read" } });
check(agent.status === 201 && agent.json?.token, "the iPhone makes an agent token", agent.json);
check((await http("POST", "/api/agent/list_tags", { token: agent.json.token, body: {} })).status === 200, "the agent token works");
const wsURL = BASE.replace(/^http/, "ws") + "/api/sync?since=0";
const socket = openSocket(wsURL, { Authorization: `Bearer ${phone.token}` });
await socket.opened;
check((await http("DELETE", `/api/devices/${phone.device}`, { token: mac.token })).status === 204, "remove the iPhone");
const closeCode = await Promise.race([socket.closed, new Promise((r) => setTimeout(() => r("timeout"), 5000))]);
check(closeCode === 4001, "its open socket closes with 4001", closeCode);
check((await http("GET", "/api/devices", { token: phone.token })).status === 401, "its token stops at once");
const sha = "0".repeat(64);
check((await http("HEAD", `/api/blobs/${sha}`, { token: phone.token })).status === 401, "its blob requests fail");
check((await http("PUT", "/api/share/removed-device", { token: phone.token, body: { pageId: "x", html: "<p>x</p>", blobs: [] } })).status === 401,
  "its share requests fail");
check((await http("POST", "/api/agent/list_tags", { token: agent.json.token, body: {} })).status === 401, "the agent token it made stops");
check(!(await http("GET", "/api/agents", { token: mac.token })).json.agents.some((a) => a.id === agent.json.id), "and leaves the agent list");
const again = openSocket(wsURL, { Authorization: `Bearer ${phone.token}` });
check(await again.closed === 4001, "a new socket with its token closes with 4001");
check((await redeem(unused.json.code, "Later")).status === 403, "its unused pairing code is gone");

// Recovery: once, then a new one. A lost reply: the retry with the same nonce gets the same reply.
const nonce = "retry-0123456789abcdef";
r = await redeem(mac.recovery, "New Mac", undefined, nonce);
check(r.status === 200 && r.json?.token && r.json.recovery && r.json.recovery !== mac.recovery, "the recovery code signs in and is replaced", r.json);
const recovered = r.json;
const retry = await redeem(mac.recovery.toLowerCase(), "New Mac", undefined, nonce);
check(retry.status === 200 && JSON.stringify(retry.json) === JSON.stringify(recovered), "a retry with the same request gets the same reply", retry.json);
check((await redeem(mac.recovery, "Another", undefined, "other-0123456789abcdef")).status === 403, "another request gets 403");
check((await redeem(mac.recovery, "Another")).status === 403, "a recovery code works once");
check((await http("GET", "/api/devices", { token: recovered.token })).status === 200, "the recovered device's token works");
check((await http("GET", "/api/devices", { token: recovered.token })).json.devices.length === 2, "the retry made no second device");

// A new recovery code from a signed-in device: the old one stops.
check((await http("POST", "/api/recovery")).status === 401, "a new recovery code needs a device token");
r = await http("POST", "/api/recovery", { token: mac.token });
check(r.status === 200 && /^([0-9A-Z]{4}-){5}[0-9A-Z]{4}$/.test(r.json?.recovery ?? "") && r.json.recovery !== recovered.recovery, "a new recovery code", r.json);
check((await redeem(recovered.recovery, "Old")).status === 403, "the old recovery code stops working");
const fresh = await redeem(r.json.recovery, "Via new");
check(fresh.status === 200 && fresh.json?.recovery, "the new one signs in", fresh.json);

const size = await http("GET", "/api/vault", { token: mac.token });
check(size.status === 200 && size.json?.size > 0, "vault size", size.json);

// Rate limit: ten wrong codes from one address, then even a right one waits (wrangler dev passes the
// client's CF-Connecting-IP through, as Docker does).
const ip = { "CF-Connecting-IP": "203.0.113.7" };
for (let i = 0; i < 10; i++) await redeem("ZZZZ-ZZZZ-ZZZZ", "x", ip);
const pair2 = await http("POST", "/api/pair", { token: mac.token });
r = await redeem(pair2.json.code, "Blocked", ip);
check(r.status === 429 && r.json?.error, "ten wrong codes from one address: the next waits", r);
check((await redeem(pair2.json.code, "Other address", { "CF-Connecting-IP": "203.0.113.8" })).status === 200, "another address still redeems");

// IPv6: one /64 is one address.
for (let i = 1; i <= 10; i++) await redeem("ZZZZ-ZZZZ-ZZZZ", "x", { "CF-Connecting-IP": `2001:db8:0:7::${i.toString(16)}` });
const pair3 = await http("POST", "/api/pair", { token: mac.token });
r = await redeem(pair3.json.code, "Same /64", { "CF-Connecting-IP": "2001:0db8:0000:0007:ffff:1:2:3" });
check(r.status === 429, "ten wrong codes across one IPv6 /64: the next waits", r);
check((await redeem(pair3.json.code, "Other /64", { "CF-Connecting-IP": "2001:db8:0:8::1" })).status === 200, "another /64 still redeems");

// Every address together: a flood from made-up addresses ends in 429 (last: it locks the vault for an hour).
let floodStatus = 0, sent = 0;
for (; sent < 260 && floodStatus !== 429; sent++) {
  floodStatus = (await redeem("ZZZZ-ZZZZ-ZZZZ", "x", { "CF-Connecting-IP": `10.${sent >> 8}.${sent & 255}.1` })).status;
}
check(floodStatus === 429 && sent <= 201, "wrong codes from rotating addresses hit the vault-wide limit", { floodStatus, sent });
const pair4 = await http("POST", "/api/pair", { token: mac.token });
check((await redeem(pair4.json.code, "Fresh", { "CF-Connecting-IP": "192.0.2.1" })).status === 429, "then even a fresh address waits");

console.log(`${passed} checks passed`);
