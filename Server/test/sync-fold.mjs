#!/usr/bin/env node
// The Vault's fold against `wrangler dev`. Never point it at a deployed Worker: it signs in with
// DEV_AUTH (only `wrangler dev` has it) and writes test pages.
//
//   cd Server && npx wrangler dev --port 8787          # .dev.vars: DEV_AUTH=1, ACCESS_* empty
//   node test/sync-fold.mjs [http://127.0.0.1:8787]
//
// - A delete is a floor, in any arrival order: today's note tagged, moved (newer by clock than a
//   delete made elsewhere), deleted and made again ends the same whichever order the ops come in
//   (the move kept, the older property gone), as every device has it (BitKit `deleteIsAFloorInAnyOrder`).
// - A delete arriving before a field newer than it keeps that field out of sight, and the snapshot
//   carries it (a new device brings it back with the next create, like the others).
// - `bodyVV` (a body's lineage) is accepted when well formed, refused otherwise, and an agent's
//   body write carries the lineage of the body it changed.
// Exits non-zero on the first failure.

import WebSocket from "ws";

const BASE = process.argv[2] ?? "http://127.0.0.1:8787";
if (!/^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?\/?$/.test(BASE)) throw new Error("Only against wrangler dev");

let passed = 0;
function check(cond, what, detail) {
  if (!cond) {
    console.error(`FAIL ${what}`, detail !== undefined ? JSON.stringify(detail, null, 1).slice(0, 2000) : "");
    process.exit(1);
  }
  passed++;
  console.log(`ok   ${what}`);
}

async function http(method, path, token, body) {
  const res = await fetch(BASE + path, {
    method, headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), "Content-Type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch { json = text; }
  return { status: res.status, json };
}

const health = await http("GET", "/api/health");
const signIn = await http("GET", "/api/auth/device?name=fold-test&format=json");
check(health.json?.protocol >= 2 && signIn.status === 200 && signIn.json?.token,
  "health: protocol 2; a scratch device signs in (DEV_AUTH)", { health: health.json, signIn });
const device = signIn.json.token;
const me = signIn.json.device;

const head = (await http("GET", "/api/ops?since=0", device)).json.head ?? 0;
const ws = new WebSocket(`${BASE.replace(/^http/, "ws")}/api/sync?since=${head}`, { headers: { Authorization: `Bearer ${device}` } });
const seen = [];
const acks = new Map();
ws.on("message", (m) => {
  const msg = JSON.parse(m.toString());
  if (msg.type === "ops") seen.push(...msg.ops);
  if (msg.type === "ack") for (const a of msg.acks) acks.set(a.opId, a);
});
await new Promise((ok, fail) => { ws.on("open", ok); ws.on("error", fail); });

async function push(ops) {
  ws.send(JSON.stringify({ type: "push", ops }));
  for (let i = 0; i < 100 && !ops.every((o) => acks.has(o.opId)); i++) await new Promise((r) => setTimeout(r, 50));
  return ops.map((o) => acks.get(o.opId));
}

const t0 = Date.now() - 60_000;
const hlc = (ms, node) => `${String(t0 + ms).padStart(16, "0")}-0000-${node}`;
const stamp = Date.now().toString(36);

// MARK: - A delete is a floor, in any order

function ops(id) {
  const create = (ms, node) => ({
    opId: crypto.randomUUID(), entity: "page", id, hlc: hlc(ms, node), device: me,
    fields: { kind: "daily", createdAt: t0 + ms, sortKey: "2026-12-01", dailyDate: "2026-12-01", body: "# Tuesday, December 1\n", bodyVV: {} },
  });
  return {
    made: create(10, "aaaa0001"),
    tagged: { opId: crypto.randomUUID(), entity: "page", id, hlc: hlc(15, "aaaa0001"), device: me, fields: { "props.Status": { type: "text", value: "old" } } },
    deleted: { opId: crypto.randomUUID(), entity: "page", id, hlc: hlc(20, "bbbb0002"), device: me, fields: { deleted: true } },
    madeAgain: create(30, "bbbb0002"),
    moved: { opId: crypto.randomUUID(), entity: "page", id, hlc: hlc(40, "cccc0003"), device: me, fields: { sortKey: "moved" } },
  };
}
const ids = [`fold-a-${stamp}`, `fold-b-${stamp}`, `fold-c-${stamp}`];
const orders = [
  (o) => [o.made, o.tagged, o.moved, o.deleted, o.madeAgain],
  (o) => [o.made, o.tagged, o.deleted, o.madeAgain, o.moved],
  (o) => [o.made, o.tagged, o.deleted, o.moved, o.madeAgain],
];
const acked = [];
for (let i = 0; i < 3; i++) acked.push(...await push(orders[i](ops(ids[i]))));
check(acked.every((a) => a && !a.error), "every op of the three orders stored", acked);
let snap = (await http("GET", "/api/snapshot", device)).json;
const ents = ids.map((id) => snap.entities.find((e) => e.id === id));
const canon = (f) => JSON.stringify(Object.keys(f).sort().map((k) => [k, f[k]]));
check(ents.every((e) => e && !e.deleted && e.fields.sortKey === "moved" && !("props.Status" in e.fields) && e.fields.kind === "daily"
    && canon(e.fields) === canon(ents[0].fields) && e.clocks.deleted === hlc(20, "bbbb0002")),
  "every order: alive, moved, the older property gone, the same fields, the delete kept as the floor", ents);

// A field older than the floor that arrives late is ignored.
const late = { opId: crypto.randomUUID(), entity: "page", id: ids[0], hlc: hlc(18, "aaaa0001"), device: me, fields: { icon: "star" } };
await push([late]);
snap = (await http("GET", "/api/snapshot", device)).json;
check(!("icon" in snap.entities.find((e) => e.id === ids[0]).fields), "a field older than the delete, arriving after the create, is ignored");

// MARK: - Newer than the delete: kept out of sight

const hid = `fold-h-${stamp}`;
const h = ops(hid);
const newer = { opId: crypto.randomUUID(), entity: "page", id: hid, hlc: hlc(25, "cccc0003"), device: me, fields: { "props.Mood": { type: "text", value: "kept" } } };
await push([h.made, h.deleted, newer]);
snap = (await http("GET", "/api/snapshot", device)).json;
const e = snap.entities.find((x) => x.id === hid);
const hidden = e.deleted && e.fields["props.Mood"]?.value === "kept" && !("kind" in e.fields);
await push([h.madeAgain]);
snap = (await http("GET", "/api/snapshot", device)).json;
const back = snap.entities.find((x) => x.id === hid);
check(hidden && !back.deleted && back.fields["props.Mood"]?.value === "kept",
  "a property newer than the delete is kept out of sight, and a newer create brings it back", { e, back });

// MARK: - bodyVV

const page = `fold-v-${stamp}`;
const bad = { opId: crypto.randomUUID(), entity: "page", id: page, hlc: hlc(50, "aaaa0001"), device: me, fields: { body: "x\n", bodyVV: { "bad node!": "nope" } } };
const refused = (await push([bad]))[0]?.error?.includes("bodyVV");
const made = { opId: crypto.randomUUID(), entity: "page", id: page, hlc: hlc(51, "aaaa0001"), device: me,
  fields: { kind: "note", createdAt: t0 + 51, parentId: null, sortKey: "zz", body: "# Lineage\none\n", bodyVV: {} } };
const edit = { opId: crypto.randomUUID(), entity: "page", id: page, hlc: hlc(52, "aaaa0001"), device: me,
  fields: { body: "# Lineage\none\ntwo\n", bodyBase: made.hlc, bodyVV: { aaaa0001: made.hlc } } };
const stored = (await push([made, edit])).every((a) => a && !a.error);
const W = (await http("POST", "/api/agents", device, { name: "Fold Writer", scope: "write" })).json.token;
const before = seen.length;
const r = await http("POST", "/api/agent/update_page", W, { id: page, append: "three" });
for (let i = 0; i < 40 && !seen.slice(before).some((o) => o.id === page && o.fields.body); i++) await new Promise((r) => setTimeout(r, 50));
const op = seen.slice(before).find((o) => o.id === page && o.fields.body);
check(refused && stored && r.status === 200 && op && op.fields.bodyBase === edit.hlc && op.fields.bodyVV?.aaaa0001 === edit.hlc,
  "bodyVV: refused when malformed, stored when well formed; an agent's body carries its base and lineage", { refused, stored, r: r.json, op });

// Leave the vault joinable: four live daily pages for one date under made-up ids (a device's are
// `PageID.daily(date)`, one per date) would stop any device bootstrapping it later (dailyDate is unique).
const cleanup = [...ids, hid].map((id) => ({ opId: crypto.randomUUID(), entity: "page", id, hlc: hlc(60, "dddd0004"), device: me, fields: { deleted: true } }));
check((await push(cleanup)).every((a) => a && !a.error), "this run's daily pages deleted again");

console.log(`\n${passed} checks passed`);
// The socket and fetch's keep-alive connections would hold the process open for ~10 s more.
ws.terminate();
process.exit(0);
