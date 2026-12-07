#!/usr/bin/env node
// Sign-in modes across restarts, and code expiry. Starts its own `wrangler dev` instances (test/lib/wrangler.mjs):
// the URL tools/server-test.sh passes is ignored. Never point it at a deployed Worker.
//
//   node test/sign-in-modes.mjs
//
// - A vault signed in to through Access (DEV_AUTH here) restarted with no Access vars is claimed: no setup
//   code on `/`, health `claimed: true`, wrong codes refused; its device token still works.
// - Exactly one Access var set: sign-in answers 503 (never setup codes); device tokens keep working.
// - With `DEV_CLOCK=1` (`X-Bit-Now`): a setup code lasts its hour and is the same on every visit until ten
//   minutes are left; two valid setup codes redeemed at once claim the server once; a pairing code lasts
//   ten minutes; a kept redeem reply lasts five.
// Exits non-zero on the first failure.

import { scratch, wrangler } from "./lib/wrangler.mjs";

let passed = 0;
let stopCurrent = async () => {};
async function check(cond, what, detail) {
  if (!cond) {
    console.error(`FAIL ${what}`, detail !== undefined ? JSON.stringify(detail).slice(0, 2000) : "");
    await stopCurrent();
    process.exit(1);
  }
  passed++;
  console.log(`ok   ${what}`);
}

function client(base) {
  return async function http(method, path, { token, body, headers = {}, at } = {}) {
    const res = await fetch(base + path, {
      method,
      headers: {
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
        ...(body !== undefined ? { "Content-Type": "application/json" } : {}),
        ...(at ? { "X-Bit-Now": String(at) } : {}),
        ...headers,
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await res.text();
    let json = null;
    try { json = JSON.parse(text); } catch {}
    return { status: res.status, json, text };
  };
}
const codeOf = (html) => html.match(/<output id="code">([^<]*)<\/output>/)?.[1];
const MIN = 60_000;

const data = scratch();
try {
  // 1. A vault signed in to through Access: one device, no setup code ever.
  let server = await wrangler(data.dir, { DEV_AUTH: "1" });
  stopCurrent = server.stop;
  let http = client(server.base);
  const sign = await http("GET", "/api/auth/device?name=Owner&format=json");
  await check(typeof sign.json?.token === "string", "signed in through Access (DEV_AUTH)", sign.json);
  const owner = sign.json;
  await server.stop();

  // 2. The same data, no Access vars (a template deploy, a Docker run that dropped them).
  server = await wrangler(data.dir, {});
  stopCurrent = server.stop;
  http = client(server.base);
  let health = await http("GET", "/api/health");
  await check(health.status === 200 && health.json?.auth === "setup" && health.json.claimed === true, "no vars: the vault counts as claimed", health.json);
  const page = await http("GET", "/");
  await check(page.status === 200 && !codeOf(page.text) && page.text.includes("This is a bit server"), "no vars: no setup code on /", page.text.slice(0, 300));
  const r = await http("POST", "/api/redeem", { body: { code: "AAAA-AAAA-AAAA", name: "Stranger", request: "stranger-request-0001" } });
  await check(r.status === 403, "no vars: a guessed code is refused", r.json);
  const devices = await http("GET", "/api/devices", { token: owner.token });
  await check(devices.status === 200 && devices.json.devices.length === 1, "no vars: the owner's token works, one device", devices.json);
  await server.stop();

  // 3. Only one Access var: fail closed.
  for (const vars of [{ ACCESS_AUD: "aud-tag" }, { ACCESS_TEAM_DOMAIN: "https://team.cloudflareaccess.com" }]) {
    server = await wrangler(data.dir, vars);
    stopCurrent = server.stop;
    http = client(server.base);
    const which = Object.keys(vars)[0];
    health = await http("GET", "/api/health");
    await check(health.status === 503 && health.json?.auth === "access" && /ACCESS_AUD/.test(health.json.error ?? "") && health.json.protocol >= 2,
      `only ${which}: health says 503 and why`, health.json);
    const root = await http("GET", "/");
    await check(root.status === 503 && !codeOf(root.text), `only ${which}: / shows no setup code`, root.text.slice(0, 300));
    const x = await http("POST", "/api/redeem", { body: { code: "AAAA-AAAA-AAAA", name: "Stranger", request: "stranger-request-0002" } });
    await check(x.status === 503 && x.json?.error, `only ${which}: redeem is 503`, x);
    await check((await http("GET", "/api/auth/device?name=x&format=json")).status === 503, `only ${which}: Access sign-in is 503`);
    await check((await http("GET", "/api/devices", { token: owner.token })).status === 200, `only ${which}: device tokens keep working`);
    await server.stop();
  }
} finally {
  await stopCurrent();
  data.cleanup();
}

// 4. Expiry and concurrency on a fresh setup-code server with a settable clock.
const fresh = scratch();
try {
  const server = await wrangler(fresh.dir, { DEV_CLOCK: "1" });
  stopCurrent = server.stop;
  const http = client(server.base);
  const t0 = Date.now();
  const show = async (at) => codeOf((await http("GET", "/", { at })).text);
  const redeem = (code, at, request = "t-" + crypto.randomUUID().replace(/-/g, ""), name = "Device") =>
    http("POST", "/api/redeem", { body: { code, name, request }, at });

  const A = await show(t0);
  await check(A && (await show(t0 + 30 * MIN)) === A, "a setup code is the same on a later visit");
  let shown = new Set();
  for (let i = 0; i < 10; i++) shown.add(await show(t0 + 31 * MIN + i));
  await check(shown.size === 1 && shown.has(A), "ten more visits: still the same code", [...shown]);
  await check((await redeem(A, t0 + 61 * MIN)).status === 403, "a setup code expires after an hour");

  const t1 = t0 + 62 * MIN;
  const C = await show(t1);
  await check(C && C !== A, "after it expires, a new code", C);
  const D = await show(t1 + 51 * MIN);
  await check(D && D !== C, "with ten minutes left, the next visit gets the next code");
  // Both valid at once; redeemed together, exactly one claims the server.
  const at = t1 + 52 * MIN;
  const race = await Promise.all([C, D, C, D, C].map((code, i) => redeem(code, at, `race-request-${i}-0123456789`, `Claim ${i}`)));
  const winners = race.filter((x) => x.status === 200);
  await check(winners.length === 1 && winners[0].json.recovery, "two setup codes redeemed at once: one claim", race.map((x) => x.status));
  const owner = winners[0].json;
  await check((await redeem(C, at)).status === 403 && (await redeem(D, at)).status === 403, "after the claim, no setup code works");
  const list = await http("GET", "/api/devices", { token: owner.token });
  await check(list.json?.devices.length === 1, "one device in the vault", list.json);

  // A pairing code lasts ten minutes.
  const t2 = at + MIN;
  const late = await http("POST", "/api/pair", { token: owner.token, at: t2 });
  await check(late.status === 201 && late.json.expiresAt === t2 + 10 * MIN, "a pairing code for ten minutes", late.json);
  await check((await redeem(late.json.code, t2 + 11 * MIN)).status === 403, "a pairing code expires after ten minutes");
  const ok = await http("POST", "/api/pair", { token: owner.token, at: t2 });
  const nonce = "keep-request-0123456789";
  const first = await redeem(ok.json.code, t2 + 9 * MIN, nonce);
  await check(first.status === 200 && first.json.token, "redeemed within ten minutes", first.json);
  const again = await redeem(ok.json.code, t2 + 13 * MIN, nonce);
  await check(again.status === 200 && again.json.token === first.json.token, "a retry within five minutes gets the same reply", again.json);
  await check((await redeem(ok.json.code, t2 + 15 * MIN, nonce)).status === 403, "after five minutes the reply is gone");
} finally {
  await stopCurrent();
  fresh.cleanup();
}

console.log(`${passed} checks passed`);
process.exit(0);
