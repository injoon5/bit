#!/usr/bin/env node
// Add Device on a server signed in to through Access (DEV_AUTH stands in for it under `wrangler dev`).
// Never point it at a deployed Worker.
//
//   node test/pairing.mjs [http://127.0.0.1:8787]
//
// - Health says `auth: "access"` and the protocol; `/` stays a 404 and shows no setup code.
// - A signed-in device mints a pairing code; a new device redeems it once for its own token.
// - Setup and recovery codes don't exist behind Access (`/api/recovery` is a 404); a removed device's token stops at once.
// - Redeem is `/api/redeem` with a `request` nonce, outside the Access path `/api/auth`.
// Exits non-zero on the first failure.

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

async function http(method, path, { token, body } = {}) {
  const res = await fetch(BASE + path, {
    method,
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(body !== undefined ? { "Content-Type": "application/json" } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch {}
  return { status: res.status, json, text };
}

const health = await http("GET", "/api/health");
check(health.json?.auth === "access" && health.json.protocol >= 2 && health.json.claimed === undefined, "health: access, protocol", health.json);
check((await http("GET", "/")).status === 404, "no root page behind Access");

const sign = await http("GET", "/api/auth/device?name=pair-test&format=json");
check(typeof sign.json?.token === "string", "signed in (DEV_AUTH)", sign.json);
const a = sign.json;

const pair = await http("POST", "/api/pair", { token: a.token });
check(pair.status === 201 && pair.json?.code, "a pairing code", pair.json);
check((await http("POST", "/api/recovery", { token: a.token })).status === 404, "no recovery codes behind Access");
let r = await http("POST", "/api/redeem", { body: { code: pair.json.code, name: "pair-test 2", request: "pairing-test-request-1" } });
check(r.status === 200 && r.json?.token && !r.json.recovery, "redeemed for a token", r.json);
const b = r.json;
check((await http("POST", "/api/redeem", { body: { code: pair.json.code, name: "again", request: "pairing-test-request-2" } })).status === 403, "once");
const list = await http("GET", "/api/devices", { token: b.token });
check(list.status === 200 && list.json.current === b.device && list.json.devices.some((d) => d.id === a.device), "the new device is in the vault", list.json);

// Sizes and removal.
check((await http("GET", "/api/vault", { token: b.token })).json?.size > 0, "vault size");
check((await http("DELETE", `/api/devices/${b.device}`, { token: a.token })).status === 204, "remove it");
check((await http("GET", "/api/devices", { token: b.token })).status === 401, "its token stops at once");
check((await http("DELETE", `/api/devices/${a.device}`, { token: a.token })).status === 204, "sign the test device out");

console.log(`${passed} checks passed`);
