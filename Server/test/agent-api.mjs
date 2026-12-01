#!/usr/bin/env node
// The agent API against `wrangler dev` (M8-7, the remote half). Never point it at bit.ij5.dev:
// it signs in with DEV_AUTH (only `wrangler dev` has it) and writes test pages.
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
if (/ij5\.dev/.test(BASE)) throw new Error("Only against wrangler dev");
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
async function mcp(token, method, params) {
  const r = await http("POST", "/mcp", token, { jsonrpc: "2.0", id: ++rpcId, method, params });
  return r;
}

// MARK: - Sign in a scratch device, mint tokens

const health = await http("GET", "/api/health");
check(health.json?.features?.includes("agents"), "health lists the agents feature", health.json);

const signIn = await http("GET", "/api/auth/device?name=agent-test&format=json");
check(signIn.status === 200 && signIn.json?.token, "a scratch device signs in (DEV_AUTH)", signIn);
const device = signIn.json.token;

check((await http("POST", "/api/agents", null, { name: "x", scope: "read" })).status === 401, "minting needs a device token");
const writeMint = await http("POST", "/api/agents", device, { name: "Test Writer", scope: "write" });
check(writeMint.status === 201 && writeMint.json.token.startsWith("bit_agent_"), "mint a read-and-write token", writeMint.json);
const W = writeMint.json.token;
const R = (await http("POST", "/api/agents", device, { name: "Test Reader", scope: "read" })).json.token;
check((await http("POST", "/api/agents", W, { name: "x", scope: "write" })).status === 401, "an agent token can't mint tokens");
check((await http("GET", "/api/ops?since=0", W)).status === 401, "an agent token can't use the sync routes");
check((await tool(device, "search", { query: "x" })).status === 401, "a device token can't call the agent API");

const listed = await http("GET", "/api/agents", device);
check(listed.json.agents.some((a) => a.name === "Test Writer" && a.scope === "write") && !JSON.stringify(listed.json).includes("bit_agent_"),
  "list agents: names and scopes, never tokens", listed.json);

// A device socket, to see the agent's ops arrive like any other device's.
const head = (await http("GET", "/api/ops?since=0", device)).json.head ?? 0;
const seen = [];
const ws = new WebSocket(`${BASE.replace(/^http/, "ws")}/api/sync?since=${head}`, { headers: { Authorization: `Bearer ${device}` } });
ws.on("message", (m) => { const msg = JSON.parse(m.toString()); if (msg.type === "ops") seen.push(...msg.ops); });
await new Promise((ok, fail) => { ws.on("open", ok); ws.on("error", fail); });

// MARK: - Every tool

const stamp = Date.now().toString(36);
const created = await tool(W, "create_page", { title: `Agent test ${stamp}` });
check(created.status === 200 && created.json.id && created.json.updated, "create_page by title", created.json);
const pageId = created.json.id;

const fromMd = await tool(W, "create_page", {
  markdown: `---\ntags: [agenttest, inbox]\nrating: 4\ndue: 2026-12-24\nlink: https://example.com\n---\n# Agent markdown ${stamp}\n\nBody with #inline-tag and @2026-12-03.\n`,
  parentId: pageId,
});
check(fromMd.status === 200, "create_page from markdown with front matter, under a parent", fromMd.json);
const child = fromMd.json.id;

const read = await tool(R, "read_page", { id: child });
check(read.json.props.Tags?.join() === "agenttest,inbox" && read.json.props.rating === 4 && read.json.props.due === "2026-12-24"
  && read.json.props.link === "https://example.com" && read.json.parentId === pageId, "read_page: typed properties from front matter", read.json);
check(read.json.markdown.startsWith("---\nid: " + child) && read.json.markdown.includes(`# Agent markdown ${stamp}`), "read_page: markdown is front matter + body");
check(read.json.path === `Agent test ${stamp} › Agent markdown ${stamp}`, "read_page: path", read.json.path);
check((await tool(R, "read_page", { title: `agent MARKDOWN ${stamp}` })).json.id === child, "read_page by title, any case");
check(!("markdown" in (await tool(R, "read_page", { id: child, format: "json" })).json), "read_page format json has no markdown");
check((await tool(R, "read_page", { id: `[[x|p:${child}]]` })).json.id === child, "an id may be a [[Title|p:id]] link");

await tool(W, "create_page", { title: `Twin ${stamp}` });
await tool(W, "create_page", { title: `Twin ${stamp}` });
const twin = await tool(R, "read_page", { title: `Twin ${stamp}` });
check(twin.status === 409 && twin.json.error.code === "ambiguous" && twin.json.error.candidates.length === 2, "ambiguous title lists the candidates", twin.json);
const missing = await tool(R, "read_page", { id: "0190aaaa-0000-7000-8000-000000000000" });
check(missing.status === 404 && missing.json.error.code === "not_found", "not_found", missing.json);

const s1 = await tool(R, "search", { query: `markdown ${stamp}` });
check(s1.json[0]?.id === child && s1.json[0].path && s1.json[0].kind === "note" && s1.json[0].updated, "search words", s1.json);
check((await tool(R, "search", { query: "#agenttest" })).json.some((x) => x.id === child), "search #tag finds a Tags property");
check((await tool(R, "search", { query: "#inline-tag" })).json.some((x) => x.id === child), "search #tag finds an inline tag");
check((await tool(R, "search", { query: "example.com" })).json.some((x) => x.id === child), "search matches property values");

const tree = await tool(R, "list_tree", { depth: 2 });
const node = tree.json.find((n) => n.id === pageId);
check(node?.children?.some((c) => c.id === child), "list_tree depth 2", node);

const tags = await tool(R, "list_tags");
check(tags.json.some((t) => t.tag === "agenttest" && t.count >= 1), "list_tags", tags.json.slice(0, 5));

// update_page: append, replace, body with a stale base merging
const base = (await tool(R, "read_page", { id: pageId })).json;
const ap = await tool(W, "update_page", { id: pageId, append: "- [ ] appended by the agent" });
check(ap.status === 200 && ap.json.merged === false, "update_page append", ap.json);
const rp = await tool(W, "update_page", { id: pageId, replace: { find: "appended", with: "added" } });
check(rp.status === 200, "update_page replace", rp.json);
check((await tool(W, "update_page", { id: pageId, replace: { find: "nowhere to be found", with: "x" } })).json.error?.code === "not_found",
  "update_page replace fails when not found");
const merged = await tool(W, "update_page", { id: pageId, body: base.body + "\nA paragraph the agent wrote.\n", baseUpdated: base.updated });
const afterMerge = (await tool(R, "read_page", { id: pageId })).json.body;
check(merged.json.merged === true && afterMerge.includes("- [ ] added by the agent") && afterMerge.includes("A paragraph the agent wrote."),
  "update_page body with a stale baseUpdated merges with what changed since", { merged: merged.json, afterMerge });
check((await tool(W, "update_page", { id: pageId, body: "x", append: "y" })).json.error?.code === "invalid", "update_page takes exactly one change");

// A device whose clock runs ten minutes ahead edits a page; the agent's next writes share that millisecond.
// A stale baseUpdated from before the agent's own append must still merge (updated carries the HLC counter).
const ahead = (await tool(W, "create_page", { title: `Ahead ${stamp}` })).json.id;
const future = String(Date.now() + 600_000).padStart(16, "0") + "-0000-" + signIn.json.device;
ws.send(JSON.stringify({ type: "push", ops: [{ opId: crypto.randomUUID(), entity: "page", id: ahead, fields: { body: `# Ahead ${stamp}\none\ntwo\n` }, hlc: future, device: signIn.json.device }] }));
await new Promise((r) => setTimeout(r, 300));
const seenAhead = (await tool(R, "read_page", { id: ahead })).json;
await tool(W, "update_page", { id: ahead, append: "three (appended)" });
const afterAppend = (await tool(R, "read_page", { id: ahead })).json;
const stale = await tool(W, "update_page", { id: ahead, body: seenAhead.body.replace("two", "TWO"), baseUpdated: seenAhead.updated });
const aheadBody = (await tool(R, "read_page", { id: ahead })).json.body;
check(afterAppend.updated !== seenAhead.updated && stale.json.merged === true && aheadBody.includes("TWO") && aheadBody.includes("three (appended)"),
  "a device clock ahead: the agent's write gets an updated of its own, and a stale baseUpdated still merges", { seen: seenAhead.updated, afterAppend: afterAppend.updated, stale: stale.json, aheadBody });
// Two device versions in one millisecond: which one the agent read is unknown, so conflict (never a blind overwrite).
const twice = (await tool(W, "create_page", { title: `Twice ${stamp}` })).json.id;
const ms16 = String(Date.now() + 700_000).padStart(16, "0");
ws.send(JSON.stringify({ type: "push", ops: [0, 1].map((n) => ({ opId: crypto.randomUUID(), entity: "page", id: twice,
  fields: { body: `# Twice ${stamp}\nversion ${n}\n` }, hlc: `${ms16}-000${n}-${signIn.json.device}`, device: signIn.json.device })) }));
await new Promise((r) => setTimeout(r, 300));
const twiceRead = (await tool(R, "read_page", { id: twice })).json;
const twiceWrite = await tool(W, "update_page", { id: twice, body: twiceRead.body + "more\n", baseUpdated: twiceRead.updated });
check(twiceWrite.status === 409 && twiceWrite.json.error.code === "conflict", "two versions in one millisecond: conflict, not an overwrite", twiceWrite.json);
// The token that read it knows which one it was handed: its write applies.
const ownRead = (await tool(W, "read_page", { id: twice })).json;
const ownWrite = await tool(W, "update_page", { id: twice, body: ownRead.body + "more\n", baseUpdated: ownRead.updated });
check(ownWrite.status === 200 && ownWrite.json.merged === false, "two versions in one millisecond, read by this token: the write applies", ownWrite.json);
// A device version lands in that same millisecond after the read: merged from the version read, nothing lost.
const race = (await tool(W, "create_page", { title: `Race ${stamp}` })).json.id;
const ms17 = String(Date.now() + 800_000).padStart(16, "0");
const racePush = (n, body) => ws.send(JSON.stringify({ type: "push", ops: [{ opId: crypto.randomUUID(), entity: "page", id: race,
  fields: { body }, hlc: `${ms17}-000${n}-${signIn.json.device}`, device: signIn.json.device }] }));
racePush(0, `# Race ${stamp}\nalpha\nbeta\ngamma\n`);
racePush(1, `# Race ${stamp}\nALPHA\nbeta\ngamma\n`);
await new Promise((r) => setTimeout(r, 300));
const raceRead = (await tool(W, "read_page", { id: race })).json;
racePush(2, `# Race ${stamp}\nALPHA\nbeta\nGAMMA\n`);
await new Promise((r) => setTimeout(r, 300));
const raceWrite = await tool(W, "update_page", { id: race, body: raceRead.body.replace("beta", "BETA"), baseUpdated: raceRead.updated });
const raceBody = (await tool(R, "read_page", { id: race })).json.body;
check(raceWrite.status === 200 && raceWrite.json.merged === true && raceBody === `# Race ${stamp}\nALPHA\nBETA\nGAMMA\n`,
  "a version in the read's millisecond after the read: merged from the version read", { raceWrite: raceWrite.json, raceBody });

// set_property
const sp = await tool(W, "set_property", { id: child, name: "rating", value: "5" });
check(sp.json.props.rating === 5, "set_property is typed by the existing property (a number)", sp.json);
const sp2 = await tool(W, "set_property", { id: child, name: "Seen", value: true });
check(sp2.json.props.Seen === true, "set_property infers a checkbox", sp2.json);
const sp3 = await tool(W, "set_property", { id: child, name: "Seen", value: null });
check(!("Seen" in sp3.json.props), "set_property null removes", sp3.json);
check((await tool(W, "set_property", { id: child, name: "rating", value: "lots" })).json.error?.code === "invalid", "set_property refuses a non-number");

// query_collection
const coll = (await tool(W, "create_page", { title: `Reading ${stamp}`, kind: "collection" })).json.id;
for (const [t, status] of [["Dune", "Done"], ["Emma", "In progress"], ["Ulysses", "Not started"]]) {
  const row = (await tool(W, "create_page", { markdown: `---\nStatus: ${status}\nDate: 2026-12-0${t.length % 9}\n---\n# ${t}\n`, parentId: coll })).json.id;
  check(!!row, `a row ${t} in the collection`);
}
const q = await tool(R, "query_collection", { id: coll });
check(q.json.columns.map((c) => c.name).join() === "Status,Date" && q.json.rows.length === 3 && q.json.view === "Table", "query_collection default view", q.json);
const qf = await tool(R, "query_collection", { id: coll, filters: [{ property: "Status", op: "is", value: "Done" }] });
check(qf.json.rows.length === 1 && qf.json.rows[0].title === "Dune" && qf.json.rows[0].props.Status === "Done", "query_collection filters", qf.json);
const qs = await tool(R, "query_collection", { id: coll, sort: { property: "title", descending: true } });
check(qs.json.rows.map((r) => r.title).join() === "Ulysses,Emma,Dune", "query_collection sort", qs.json.rows);
check((await tool(R, "list_tree")).json.find((n) => n.id === coll)?.rows === 3, "list_tree counts a collection's rows instead of listing them");

// append_daily
const day = await tool(W, "append_daily", { text: `- from the agent ${stamp}`, date: "2026-12-25" });
check(day.status === 200 && day.json.date === "2026-12-25", "append_daily makes the day from the template", day.json);
const day2 = await tool(W, "append_daily", { text: "- a second line", date: "2026-12-25" });
const dayBody = (await tool(R, "read_page", { id: day.json.id })).json.body;
check(day2.json.id === day.json.id && dayBody.startsWith("# Friday, December 25") && dayBody.includes(`- from the agent ${stamp}\n- a second line`),
  "append_daily appends to the same day", dayBody);

check((await tool(W, "export")).json.error?.code === "invalid", "export is not offered remotely");

// MARK: - Revisions and the device socket

// A device's edit between the agent's changes starts a new burst (asks-3): the agent's next change keeps another revision.
const yours = `${(await tool(R, "read_page", { id: pageId })).json.body}A line you wrote.\n`;
ws.send(JSON.stringify({ type: "push", ops: [{ opId: crypto.randomUUID(), entity: "page", id: pageId, fields: { body: yours },
  hlc: `${String(Date.now() + 1000).padStart(16, "0")}-0000-${signIn.json.device}`, device: signIn.json.device }] }));
await new Promise((r) => setTimeout(r, 300));
check((await tool(W, "update_page", { id: pageId, append: "after yours" })).status === 200, "update_page append after a device's edit");
await tool(W, "update_page", { id: pageId, append: "and again" });
await new Promise((r) => setTimeout(r, 300));
const agentOps = seen.filter((o) => o.device === "agent-test-writer");
check(agentOps.some((o) => o.entity === "page" && o.id === pageId) && agentOps.every((o) => /^\d{16}-[0-9a-f]{4,8}-agent-test-writer$/.test(o.hlc)),
  "the device socket gets the agent's ops (device agent-test-writer, an HLC of its own)", agentOps.slice(0, 2));
const revisions = seen.filter((o) => o.entity === "revision" && o.fields.pageId === pageId);
// Append, replace and a merged body in a row are one burst: one revision, the body from before it (asks-3).
check(revisions.length === 2 && revisions.every((r) => r.fields.reason === "agent" && r.fields.device === "agent-test-writer")
  && revisions[0].fields.body === base.body && revisions[1].fields.body === yours,
  "an agent's burst of changes keeps one revision (reason agent, the body before it); a device's edit starts a new one", revisions.map((r) => r.fields));

// MARK: - MCP

const init = await mcp(W, "initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "test", version: "1" } });
check(init.json.result?.protocolVersion === "2025-06-18" && init.json.result.capabilities.tools, "MCP initialize", init.json);
check((await http("POST", "/mcp", W, { jsonrpc: "2.0", method: "notifications/initialized" })).status === 202, "MCP notification: 202");
const listedTools = await mcp(W, "tools/list");
const names = listedTools.json.result.tools.map((t) => t.name).sort().join();
check(names === "append_daily,create_page,import,list_tags,list_tree,query_collection,read_page,search,set_property,update_page"
  && listedTools.json.result.tools.every((t) => t.inputSchema?.type === "object"), "MCP tools/list: the contract's tools with JSON schemas", names);
const call = await mcp(R, "tools/call", { name: "read_page", arguments: { id: child, format: "json" } });
check(JSON.parse(call.json.result.content[0].text).id === child && call.json.result.structuredContent?.id === child, "MCP tools/call", call.json);
const mcpErr = await mcp(R, "tools/call", { name: "create_page", arguments: { title: "nope" } });
check(mcpErr.json.result.isError === true && JSON.parse(mcpErr.json.result.content[0].text).error.code === "read_only", "MCP tool error: isError, read_only");
check((await http("POST", "/mcp", null, { jsonrpc: "2.0", id: 1, method: "tools/list" })).status === 401, "MCP without a token: 401");
check((await fetch(BASE + "/mcp", { method: "POST", headers: { Authorization: `Bearer ${R}`, Origin: "https://evil.example" }, body: "{}" })).status === 403,
  "MCP refuses a foreign Origin");

// MARK: - Read only, rate limit, revocation

const ro = await tool(R, "update_page", { id: pageId, append: "x" });
check(ro.status === 403 && ro.json.error.code === "read_only", "a read token can't write", ro.json);
check((await tool(R, "import", { files: [{ path: "a.md", markdown: "# A" }], dryRun: true })).status === 200, "a read token may dry-run an import");

const burst = (await http("POST", "/api/agents", device, { name: "Burst", scope: "write" })).json.token;
const burstPage = (await tool(burst, "create_page", { title: `Burst ${stamp}` })).json.id;
let statuses = [];
for (let i = 0; i < 60; i++) statuses.push((await tool(burst, "update_page", { id: burstPage, append: `line ${i}` })).status);
check(statuses.slice(0, 59).every((s) => s === 200) && statuses[59] === 429, "60 writes a minute per token, then 429", statuses.slice(55));
check((await tool(burst, "search", { query: "Burst" })).status === 200, "reads aren't rate limited");

const ids = (await http("GET", "/api/agents", device)).json.agents;
const writerId = writeMint.json.id;
check((await http("DELETE", `/api/agents/${writerId}`, device)).status === 204, "revoke a token");
const after = await tool(W, "search", { query: "x" });
check(after.status === 401, "a revoked token is refused at once", after);
check(!(await http("GET", "/api/agents", device)).json.agents.some((a) => a.id === writerId), "a revoked token leaves the list");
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
const EXPECTED_ROOT = FIXTURES;
for (const vaultName of ["obsidian", "notion"]) {
  const root = join(FIXTURES, vaultName);
  if (!existsSync(root)) continue;
  const files = [], attachments = [];
  for (const p of walk(root)) {
    const rel = relative(root, p).split("\\").join("/");
    if (/\.(md|markdown|csv)$/i.test(rel)) files.push({ path: rel, markdown: readFileSync(p, "utf8") });
    else attachments.push({ path: rel, base64: readFileSync(p).toString("base64") });
  }
  const expectedPath = join(EXPECTED_ROOT, vaultName, "expected.json");
  const expected = existsSync(expectedPath) ? JSON.parse(readFileSync(expectedPath, "utf8")) : null;
  const parent = (await tool(importer, "create_page", { title: `Import ${vaultName} ${stamp}` })).json.id;
  const dry = await tool(importer, "import", { files, attachments, parentId: parent, dryRun: true });
  check(dry.status === 200 && dry.json.dryRun === true && dry.json.files.every((f) => !f.id || f.skipped), `import ${vaultName}: dry run reports, writes nothing`, dry.json);
  check((await tool(importer, "list_tree", { parentId: parent })).json.length === 0, `import ${vaultName}: the dry run made no pages`);
  if (dry.json.skipped > 0) {
    console.log(`note ${vaultName}: this scratch vault already holds these fixtures (\`_source\` is vault-wide); restart wrangler dev on a fresh --persist-to to compare with expected.json`);
    continue;
  }
  // A dry run's ids exist nowhere: links in its values compare as `p:?`.
  const anyId = (x) => JSON.parse(JSON.stringify(placeholders(x, new Map())).replace(/p:(\{[^}]*\}|[0-9a-f-]{36})/g, "p:?"));
  if (expected) check(sameJSON(anyId({ ...expected.result, dryRun: true }), anyId(dry.json)), `import ${vaultName}: the dry run's answer matches expected.json`,
    diff(anyId({ ...expected.result, dryRun: true }), anyId(dry.json)));
  const real = await tool(importer, "import", { files, attachments, parentId: parent });
  check(real.status === 200 && real.json.files.every((f) => f.id), `import ${vaultName}: real`, real.json);
  const sources = new Map(real.json.files.map((f) => [f.id, f.path]));
  if (expected) {
    check(sameJSON(expected.result, placeholders(real.json, sources)), `import ${vaultName}: the answer matches expected.json`, diff(expected.result, placeholders(real.json, sources)));
    const pages = await pagesUnder(parent, sources);
    check(sameJSON(expected.pages, pages), `import ${vaultName}: the pages (tree order, bodies, props, columns) match expected.json`, diff(expected.pages, pages));
    for (const b of expected.blobs) {
      const res = await fetch(`${BASE}/api/blobs/${b.sha}`, { headers: { Authorization: `Bearer ${device}` } });
      const size = (await res.arrayBuffer()).byteLength;
      check(res.status === 200 && size === b.size && res.headers.get("content-type") === b.mime, `import ${vaultName}: blob ${b.name} stored`, { status: res.status, size });
    }
  } else {
    console.log(`note ${vaultName}/expected.json isn't there yet`);
  }
  const again = await tool(importer, "import", { files, attachments, parentId: parent });
  check(again.json.created === 0 && again.json.files.every((f) => f.skipped && f.id === real.json.files.find((x) => x.path === f.path).id),
    `import ${vaultName}: importing the same paths again skips them`, again.json);
}

/** A tool answer with ids as `{source}` (RULES.md): no `id` fields, `p:<id>` in values written `p:{source}`. */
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

ws.close();
console.log(`\n${passed} checks passed`);
