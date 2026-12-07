#!/usr/bin/env node
// The agent API against `wrangler dev`. Never point it at a deployed Worker: it signs in with
// DEV_AUTH (only `wrangler dev` has it) and writes test pages.
//
//   cd Server && npx wrangler dev --port 8787          # .dev.vars: DEV_AUTH=1, ACCESS_* empty
//   node test/agent-api.mjs [http://127.0.0.1:8787]
//
// It mints a read and a write token, calls every tool over /api/agent/<tool> and MCP, checks
// read_only, the rate limit and revocation, watches a device's WebSocket for the agent's ops, and
// imports the shared fixtures (Packages/BitKit/Tests/Fixtures/agent), checking expected.json when
// it is there. Exits non-zero on the first failure.

import { readdirSync, readFileSync, statSync, existsSync } from "node:fs";
import { join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import WebSocket from "ws";

const BASE = process.argv[2] ?? "http://127.0.0.1:8787";
if (!/^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?\/?$/.test(BASE)) throw new Error("Only against wrangler dev");
// BIT_FIXTURES: another copy of the fixtures folder (default: this checkout's).
const FIXTURES = process.env.BIT_FIXTURES ?? fileURLToPath(new URL("../../Packages/BitKit/Tests/Fixtures/agent/", import.meta.url));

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
const tool = (token, name, args = {}) => http("POST", `/api/agent/${name}`, token, args);
let rpcId = 0;
const mcp = (token, method, params) => http("POST", "/mcp", token, { jsonrpc: "2.0", id: ++rpcId, method, params });
async function until(cond) {
  for (let i = 0; i < 100 && !cond(); i++) await new Promise((r) => setTimeout(r, 20));
}

// MARK: - Sign in a scratch device, mint tokens

const health = await http("GET", "/api/health");
const signIn = await http("GET", "/api/auth/device?name=agent-test&format=json");
check(health.json?.protocol >= 2 && signIn.status === 200 && signIn.json?.token,
  "health: protocol 2; a scratch device signs in (DEV_AUTH)", { health: health.json, signIn });
const device = signIn.json.token;
const me = signIn.json.device;

const writeMint = await http("POST", "/api/agents", device, { name: "Test Writer", scope: "write" });
const W = writeMint.json?.token;
const R = (await http("POST", "/api/agents", device, { name: "Test Reader", scope: "read" })).json.token;
const listed = await http("GET", "/api/agents", device);
check(writeMint.status === 201 && W.startsWith("bit_agent_")
  && listed.json.agents.some((a) => a.name === "Test Writer" && a.scope === "write") && !JSON.stringify(listed.json).includes("bit_agent_"),
  "mint a write token; the list has names and scopes, never tokens", { mint: writeMint.json, listed: listed.json });
const lanes = [
  (await http("POST", "/api/agents", null, { name: "x", scope: "read" })).status,   // minting needs a device token
  (await http("POST", "/api/agents", W, { name: "x", scope: "write" })).status,     // an agent token can't mint
  (await http("GET", "/api/ops?since=0", W)).status,                                // nor use the sync routes
  (await tool(device, "search", { query: "x" })).status,                            // a device token can't call the agent API
];
check(lanes.every((s) => s === 401), "each token kind is refused outside its routes", lanes);

// A device socket, to see the agent's ops arrive like any other device's.
const head = (await http("GET", "/api/ops?since=0", device)).json.head ?? 0;
const seen = [];
const acks = new Set();
const ws = new WebSocket(`${BASE.replace(/^http/, "ws")}/api/sync?since=${head}`, { headers: { Authorization: `Bearer ${device}` } });
ws.on("message", (m) => {
  const msg = JSON.parse(m.toString());
  if (msg.type === "ops") seen.push(...msg.ops);
  if (msg.type === "ack") for (const a of msg.acks) acks.add(a.opId);
});
await new Promise((ok, fail) => { ws.on("open", ok); ws.on("error", fail); });
/** Pushes a body from this device with the given HLC and returns once the Vault stored it. */
async function pushBody(id, body, hlc) {
  const opId = crypto.randomUUID();
  ws.send(JSON.stringify({ type: "push", ops: [{ opId, entity: "page", id, fields: { body }, hlc, device: me }] }));
  await until(() => acks.has(opId));
}

// MARK: - Every tool

const stamp = Date.now().toString(36);
const created = await tool(W, "create_page", { title: `Agent test ${stamp}` });
const pageId = created.json.id;
const fromMd = await tool(W, "create_page", {
  markdown: `---\ntags: [agenttest, inbox]\nrating: 4\ndue: 2026-12-24\nlink: https://example.com\n---\n# Agent markdown ${stamp}\n\nBody with #inline-tag and @2026-12-03.\n`,
  parentId: pageId,
});
check(created.status === 200 && pageId && created.json.updated && fromMd.status === 200,
  "create_page by title, and from markdown with front matter under a parent", { created: created.json, fromMd: fromMd.json });
const child = fromMd.json.id;

const read = (await tool(R, "read_page", { id: child })).json;
check(read.props.Tags?.join() === "agenttest,inbox" && read.props.rating === 4 && read.props.due === "2026-12-24"
  && read.props.link === "https://example.com" && read.parentId === pageId
  && read.markdown.startsWith("---\nid: " + child) && read.markdown.includes(`# Agent markdown ${stamp}`)
  && read.path === `Agent test ${stamp} › Agent markdown ${stamp}`
  && (await tool(R, "read_page", { title: `agent MARKDOWN ${stamp}` })).json.id === child
  && !("markdown" in (await tool(R, "read_page", { id: child, format: "json" })).json)
  && (await tool(R, "read_page", { id: `[[x|p:${child}]]` })).json.id === child,
  "read_page: typed front matter, markdown, path; by title in any case, as json, by a [[Title|p:id]] link", read);

await tool(W, "create_page", { title: `Twin ${stamp}` });
await tool(W, "create_page", { title: `Twin ${stamp}` });
const twin = await tool(R, "read_page", { title: `Twin ${stamp}` });
const missing = await tool(R, "read_page", { id: "0190aaaa-0000-7000-8000-000000000000" });
check(twin.status === 409 && twin.json.error.code === "ambiguous" && twin.json.error.candidates.length === 2
  && missing.status === 404 && missing.json.error.code === "not_found"
  && (await tool(W, "export")).json.error?.code === "invalid",
  "errors: an ambiguous title lists the candidates; not_found; export is not offered remotely", { twin: twin.json, missing: missing.json });

const s1 = (await tool(R, "search", { query: `markdown ${stamp}` })).json;
const finds = async (query) => (await tool(R, "search", { query })).json.some((x) => x.id === child);
check(s1[0]?.id === child && s1[0].path && s1[0].kind === "note" && s1[0].updated
  && await finds("#agenttest") && await finds("#inline-tag") && await finds("example.com"),
  "search: words, #tag as a Tags property and inline, property values", s1);

const node = (await tool(R, "list_tree", { depth: 2 })).json.find((n) => n.id === pageId);
const tags = (await tool(R, "list_tags")).json;
check(node?.children?.some((c) => c.id === child) && tags.some((t) => t.tag === "agenttest" && t.count >= 1),
  "list_tree depth 2, list_tags", { node, tags: tags.slice(0, 5) });

// update_page: append, replace, body with a stale base merging
const base = (await tool(R, "read_page", { id: pageId })).json;
const ap = await tool(W, "update_page", { id: pageId, append: "- [ ] appended by the agent" });
const rp = await tool(W, "update_page", { id: pageId, replace: { find: "appended", with: "added" } });
const rpMissing = await tool(W, "update_page", { id: pageId, replace: { find: "nowhere to be found", with: "x" } });
const merged = await tool(W, "update_page", { id: pageId, body: base.body + "\nA paragraph the agent wrote.\n", baseUpdated: base.updated });
const afterMerge = (await tool(R, "read_page", { id: pageId })).json.body;
const both = await tool(W, "update_page", { id: pageId, body: "x", append: "y" });
check(ap.status === 200 && ap.json.merged === false && rp.status === 200 && rpMissing.json.error?.code === "not_found"
  && merged.json.merged === true && afterMerge.includes("- [ ] added by the agent") && afterMerge.includes("A paragraph the agent wrote.")
  && both.json.error?.code === "invalid",
  "update_page: append, replace (not_found when missing), a stale baseUpdated merges, exactly one change",
  { ap: ap.json, rp: rp.json, merged: merged.json, afterMerge, both: both.json });

// A device whose clock runs ten minutes ahead edits a page; the agent's next writes share that millisecond.
// A stale baseUpdated from before the agent's own append must still merge (updated carries the HLC counter).
const ahead = (await tool(W, "create_page", { title: `Ahead ${stamp}` })).json.id;
await pushBody(ahead, `# Ahead ${stamp}\none\ntwo\n`, String(Date.now() + 600_000).padStart(16, "0") + "-0000-" + me);
const seenAhead = (await tool(R, "read_page", { id: ahead })).json;
await tool(W, "update_page", { id: ahead, append: "three (appended)" });
const afterAppend = (await tool(R, "read_page", { id: ahead })).json;
const stale = await tool(W, "update_page", { id: ahead, body: seenAhead.body.replace("two", "TWO"), baseUpdated: seenAhead.updated });
const aheadBody = (await tool(R, "read_page", { id: ahead })).json.body;
check(afterAppend.updated !== seenAhead.updated && stale.json.merged === true && aheadBody.includes("TWO") && aheadBody.includes("three (appended)"),
  "a device clock ahead: the agent's write gets an updated of its own, and a stale baseUpdated still merges", { seen: seenAhead.updated, afterAppend: afterAppend.updated, stale: stale.json, aheadBody });
// Two device versions in one millisecond: which one the agent read is unknown, so conflict (never a blind
// overwrite); the token that read it knows which one it was handed, so its write applies.
const twice = (await tool(W, "create_page", { title: `Twice ${stamp}` })).json.id;
const ms16 = String(Date.now() + 700_000).padStart(16, "0");
for (const n of [0, 1]) await pushBody(twice, `# Twice ${stamp}\nversion ${n}\n`, `${ms16}-000${n}-${me}`);
const twiceRead = (await tool(R, "read_page", { id: twice })).json;
const twiceWrite = await tool(W, "update_page", { id: twice, body: twiceRead.body + "more\n", baseUpdated: twiceRead.updated });
const ownRead = (await tool(W, "read_page", { id: twice })).json;
const ownWrite = await tool(W, "update_page", { id: twice, body: ownRead.body + "more\n", baseUpdated: ownRead.updated });
check(twiceWrite.status === 409 && twiceWrite.json.error.code === "conflict" && ownWrite.status === 200 && ownWrite.json.merged === false,
  "two versions in one millisecond: conflict for another token's read, applied for this token's", { twiceWrite: twiceWrite.json, ownWrite: ownWrite.json });
// A device version lands in that same millisecond after the read: merged from the version read, nothing lost.
const race = (await tool(W, "create_page", { title: `Race ${stamp}` })).json.id;
const ms17 = String(Date.now() + 800_000).padStart(16, "0");
await pushBody(race, `# Race ${stamp}\nalpha\nbeta\ngamma\n`, `${ms17}-0000-${me}`);
await pushBody(race, `# Race ${stamp}\nALPHA\nbeta\ngamma\n`, `${ms17}-0001-${me}`);
const raceRead = (await tool(W, "read_page", { id: race })).json;
await pushBody(race, `# Race ${stamp}\nALPHA\nbeta\nGAMMA\n`, `${ms17}-0002-${me}`);
const raceWrite = await tool(W, "update_page", { id: race, body: raceRead.body.replace("beta", "BETA"), baseUpdated: raceRead.updated });
const raceBody = (await tool(R, "read_page", { id: race })).json.body;
check(raceWrite.status === 200 && raceWrite.json.merged === true && raceBody === `# Race ${stamp}\nALPHA\nBETA\nGAMMA\n`,
  "a version in the read's millisecond after the read: merged from the version read", { raceWrite: raceWrite.json, raceBody });

const sp = (await tool(W, "set_property", { id: child, name: "rating", value: "5" })).json;
const sp2 = (await tool(W, "set_property", { id: child, name: "Seen", value: true })).json;
const sp3 = (await tool(W, "set_property", { id: child, name: "Seen", value: null })).json;
const sp4 = (await tool(W, "set_property", { id: child, name: "rating", value: "lots" })).json;
check(sp.props.rating === 5 && sp2.props.Seen === true && !("Seen" in sp3.props) && sp4.error?.code === "invalid",
  "set_property: typed by the existing property, infers a checkbox, null removes, refuses a non-number", { sp, sp2, sp3, sp4 });

const coll = (await tool(W, "create_page", { title: `Reading ${stamp}`, kind: "collection" })).json.id;
for (const [t, status] of [["Dune", "Done"], ["Emma", "In progress"], ["Ulysses", "Not started"]]) {
  await tool(W, "create_page", { markdown: `---\nStatus: ${status}\nDate: 2026-12-0${t.length % 9}\n---\n# ${t}\n`, parentId: coll });
}
const q = (await tool(R, "query_collection", { id: coll })).json;
const qf = (await tool(R, "query_collection", { id: coll, filters: [{ property: "Status", op: "is", value: "Done" }] })).json;
const qs = (await tool(R, "query_collection", { id: coll, sort: { property: "title", descending: true } })).json;
check(q.columns.map((c) => c.name).join() === "Status,Date" && q.rows.length === 3 && q.view === "Table"
  && qf.rows.length === 1 && qf.rows[0].title === "Dune" && qf.rows[0].props.Status === "Done"
  && qs.rows.map((r) => r.title).join() === "Ulysses,Emma,Dune"
  && (await tool(R, "list_tree")).json.find((n) => n.id === coll)?.rows === 3,
  "query_collection: rows typed by the columns, the default view, filters, sort; list_tree counts the rows", { q, qf, qs: qs.rows });

const day = await tool(W, "append_daily", { text: `- from the agent ${stamp}`, date: "2026-12-25" });
const day2 = await tool(W, "append_daily", { text: "- a second line", date: "2026-12-25" });
const dayBody = (await tool(R, "read_page", { id: day.json.id })).json.body;
check(day.status === 200 && day.json.date === "2026-12-25" && day2.json.id === day.json.id
  && dayBody.startsWith("# Friday, December 25") && dayBody.includes(`- from the agent ${stamp}\n- a second line`),
  "append_daily makes the day from the template, then appends to the same day", { day: day.json, dayBody });

// MARK: - Revisions and the device socket

// A device's edit between the agent's changes starts a new burst: the agent's next change keeps another revision.
const yours = `${(await tool(R, "read_page", { id: pageId })).json.body}A line you wrote.\n`;
await pushBody(pageId, yours, `${String(Date.now() + 1000).padStart(16, "0")}-0000-${me}`);
const afterYours = await tool(W, "update_page", { id: pageId, append: "after yours" });
await tool(W, "update_page", { id: pageId, append: "and again" });
const revisions = () => seen.filter((o) => o.entity === "revision" && o.fields.pageId === pageId);
await until(() => revisions().length >= 2 && seen.some((o) => o.entity === "page" && o.id === pageId && o.fields.body?.includes("and again")));
const agentOps = seen.filter((o) => o.device === "agent-test-writer");
check(agentOps.some((o) => o.entity === "page" && o.id === pageId) && agentOps.every((o) => /^\d{16}-[0-9a-f]{4,8}-agent-test-writer$/.test(o.hlc)),
  "the device socket gets the agent's ops (device agent-test-writer, an HLC of its own)", agentOps.slice(0, 2));
// Append, replace and a merged body in a row are one burst: one revision, the body from before it.
check(afterYours.status === 200 && revisions().length === 2
  && revisions().every((r) => r.fields.reason === "agent" && r.fields.device === "agent-test-writer")
  && revisions()[0].fields.body === base.body && revisions()[1].fields.body === yours,
  "an agent's burst of changes keeps one revision (reason agent, the body before it); a device's edit starts a new one", revisions().map((r) => r.fields));

// MARK: - MCP

const init = await mcp(W, "initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "test", version: "1" } });
const notified = await http("POST", "/mcp", W, { jsonrpc: "2.0", method: "notifications/initialized" });
const listedTools = await mcp(W, "tools/list");
const names = listedTools.json.result.tools.map((t) => t.name).sort().join();
check(init.json.result?.protocolVersion === "2025-06-18" && init.json.result.capabilities.tools && notified.status === 202
  && names === "append_daily,create_page,import,list_tags,list_tree,query_collection,read_page,search,set_property,update_page"
  && listedTools.json.result.tools.every((t) => t.inputSchema?.type === "object"),
  "MCP initialize, a notification answers 202, tools/list has the contract's tools with JSON schemas", { init: init.json, names });
const call = await mcp(R, "tools/call", { name: "read_page", arguments: { id: child, format: "json" } });
const mcpErr = await mcp(R, "tools/call", { name: "create_page", arguments: { title: "nope" } });
check(JSON.parse(call.json.result.content[0].text).id === child && call.json.result.structuredContent?.id === child
  && mcpErr.json.result.isError === true && JSON.parse(mcpErr.json.result.content[0].text).error.code === "read_only",
  "MCP tools/call, and a tool error as isError", { call: call.json, mcpErr: mcpErr.json });
const noToken = (await http("POST", "/mcp", null, { jsonrpc: "2.0", id: 1, method: "tools/list" })).status;
const foreign = (await fetch(BASE + "/mcp", { method: "POST", headers: { Authorization: `Bearer ${R}`, Origin: "https://evil.example" }, body: "{}" })).status;
check(noToken === 401 && foreign === 403, "MCP refuses a missing token (401) and a foreign Origin (403)", { noToken, foreign });

// MARK: - Read only, rate limit, revocation

const ro = await tool(R, "update_page", { id: pageId, append: "x" });
const roDry = await tool(R, "import", { files: [{ path: "a.md", markdown: "# A" }], dryRun: true });
check(ro.status === 403 && ro.json.error.code === "read_only" && roDry.status === 200, "a read token can't write, but may dry-run an import", ro.json);

const burst = (await http("POST", "/api/agents", device, { name: "Burst", scope: "write" })).json.token;
const burstPage = (await tool(burst, "create_page", { title: `Burst ${stamp}` })).json.id;
const statuses = [];
for (let i = 0; i < 60; i++) statuses.push((await tool(burst, "update_page", { id: burstPage, append: `line ${i}` })).status);
check(statuses.slice(0, 59).every((s) => s === 200) && statuses[59] === 429 && (await tool(burst, "search", { query: "Burst" })).status === 200,
  "60 writes a minute per token, then 429; reads aren't rate limited", statuses.slice(55));

const ids = (await http("GET", "/api/agents", device)).json.agents;
const writerId = writeMint.json.id;
const revoked = (await http("DELETE", `/api/agents/${writerId}`, device)).status;
const after = await tool(W, "search", { query: "x" });
check(revoked === 204 && after.status === 401 && !(await http("GET", "/api/agents", device)).json.agents.some((a) => a.id === writerId),
  "a revoked token is refused at once and leaves the list", { revoked, after });
for (const a of ids.filter((a) => a.name === "Burst")) await http("DELETE", `/api/agents/${a.id}`, device);

// MARK: - Import the shared fixtures

const importer = (await http("POST", "/api/agents", device, { name: "Importer", scope: "write" })).json.token;
function walk(dir) {
  const out = [];
  for (const name of readdirSync(dir)) {
    if (name === "expected.json" || name === ".DS_Store") continue;   // dot folders go too: the import must ignore them
    const p = join(dir, name);
    if (statSync(p).isDirectory()) out.push(...walk(p)); else out.push(p);
  }
  return out;
}
for (const vaultName of ["obsidian", "notion"]) {
  const root = join(FIXTURES, vaultName);
  if (!existsSync(root)) continue;
  const files = [], attachments = [];
  for (const p of walk(root)) {
    const rel = relative(root, p).split("\\").join("/");
    if (/\.(md|markdown|csv)$/i.test(rel)) files.push({ path: rel, markdown: readFileSync(p, "utf8") });
    else attachments.push({ path: rel, base64: readFileSync(p).toString("base64") });
  }
  const expectedPath = join(FIXTURES, vaultName, "expected.json");
  const expected = existsSync(expectedPath) ? JSON.parse(readFileSync(expectedPath, "utf8")) : null;
  const parent = (await tool(importer, "create_page", { title: `Import ${vaultName} ${stamp}` })).json.id;
  const dry = await tool(importer, "import", { files, attachments, parentId: parent, dryRun: true });
  // A dry run's ids exist nowhere: links in its values compare as `p:?`.
  const anyId = (x) => JSON.parse(JSON.stringify(placeholders(x, new Map())).replace(/p:(\{[^}]*\}|[0-9a-f-]{36})/g, "p:?"));
  check(dry.status === 200 && dry.json.dryRun === true && dry.json.files.every((f) => !f.id || f.skipped)
    && (await tool(importer, "list_tree", { parentId: parent })).json.length === 0
    && (!expected || dry.json.skipped > 0 || sameJSON(anyId({ ...expected.result, dryRun: true }), anyId(dry.json))),
    `import ${vaultName}: a dry run reports what expected.json says and makes no pages`,
    expected ? diff(anyId({ ...expected.result, dryRun: true }), anyId(dry.json)) : dry.json);
  if (dry.json.skipped > 0) {
    console.log(`note ${vaultName}: this scratch vault already holds these fixtures (\`_source\` is vault-wide); restart wrangler dev on a fresh --persist-to to compare with expected.json`);
    continue;
  }
  const real = await tool(importer, "import", { files, attachments, parentId: parent });
  const sources = new Map(real.json.files.map((f) => [f.id, f.path]));
  const problems = [];
  if (real.status !== 200 || !real.json.files.every((f) => f.id)) problems.push({ real: real.json });
  if (expected) {
    if (!sameJSON(expected.result, placeholders(real.json, sources))) problems.push({ answer: diff(expected.result, placeholders(real.json, sources)) });
    const pages = await pagesUnder(parent, sources);
    if (!sameJSON(expected.pages, pages)) problems.push({ pages: diff(expected.pages, pages) });
    for (const b of expected.blobs) {
      const res = await fetch(`${BASE}/api/blobs/${b.sha}`, { headers: { Authorization: `Bearer ${device}` } });
      const size = (await res.arrayBuffer()).byteLength;
      if (res.status !== 200 || size !== b.size || res.headers.get("content-type") !== b.mime) problems.push({ blob: b.name, status: res.status, size });
    }
  } else {
    console.log(`note ${vaultName}/expected.json isn't there yet`);
  }
  const again = await tool(importer, "import", { files, attachments, parentId: parent });
  if (!(again.json.created === 0 && again.json.files.every((f) => f.skipped && f.id === real.json.files.find((x) => x.path === f.path).id))) {
    problems.push({ again: again.json });
  }
  check(problems.length === 0, `import ${vaultName}: the answer, pages and blobs match expected.json; importing the same paths again skips them`, problems);
}

/** A tool answer with ids as `{source}`: no `id` fields, `p:<id>` in values written `p:{source}`. */
function placeholders(value, sources) {
  return JSON.parse(JSON.stringify(value, (k, v) => (k === "id" ? undefined : v))
    .replace(/p:([0-9a-f-]{36})/g, (all, id) => (sources.has(id) ? `p:{${sources.get(id)}}` : all)));
}

/** The pages under `parent` as expected.json writes them, from the snapshot (parents before children, siblings in order). */
async function pagesUnder(parent, sources) {
  const snap = (await http("GET", "/api/snapshot", device)).json;
  const pages = snap.entities.filter((e) => e.entity === "page" && !e.deleted);
  const kids = (id) => pages.filter((p) => p.fields.parentId === id && !p.fields.trashedAt)
    .sort((a, b) => (a.fields.sortKey < b.fields.sortKey ? -1 : a.fields.sortKey > b.fields.sortKey ? 1 : a.id < b.id ? -1 : 1));
  const out = [];
  const visit = (p, parentSource) => {
    const props = {};
    for (const [k, v] of Object.entries(p.fields)) if (k.startsWith("props.") && v) props[k.slice(6)] = v;
    const schema = p.fields.kind === "collection" ? p.fields.schema ?? [] : null;
    const parentSchema = parentSource === null ? null : pages.find((x) => x.id === p.fields.parentId)?.fields.schema;
    const byName = {};
    for (const [k, v] of Object.entries(props)) byName[(parentSchema ?? []).find((d) => d.key === k)?.name ?? k] = v;
    const entry = {
      body: p.fields.body.replace(/p:([0-9a-f-]{36})/g, (all, id) => (sources.has(id) ? `p:{${sources.get(id)}}` : all)),
      kind: p.fields.kind, parent: parentSource, props: placeholders(byName, sources), source: sources.get(p.id), title: titleLine(p.fields.body),
    };
    if (schema) entry.columns = schema.map((d) => ({ name: d.name, options: d.options ?? [], type: d.type }));
    out.push(entry);
    for (const k of kids(p.id)) visit(k, sources.get(p.id));
  };
  for (const k of kids(parent)) visit(k, null);
  return out;
}
function titleLine(body) { return body.split("\n")[0].replace(/^#{1,6}\s+/, "").trim(); }
function sameJSON(a, b) { return JSON.stringify(normalize(a)) === JSON.stringify(normalize(b)); }
function diff(want, got) {
  const w = JSON.stringify(normalize(want), null, 1).split("\n"), g = JSON.stringify(normalize(got), null, 1).split("\n");
  const out = [];
  for (let i = 0; i < Math.max(w.length, g.length) && out.length < 30; i++) if (w[i] !== g[i]) out.push(`line ${i}: want ${w[i]} | got ${g[i]}`);
  return out;
}
function normalize(v) {
  if (Array.isArray(v)) return v.map(normalize);
  if (v && typeof v === "object") return Object.fromEntries(Object.keys(v).sort().map((k) => [k, normalize(v[k])]));
  return v;
}

console.log(`\n${passed} checks passed`);
// The socket and fetch's keep-alive connections would hold the process open for ~10 s more.
ws.terminate();
process.exit(0);
