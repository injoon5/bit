/**
 * The agent API's tools on the Worker (M8-4): the same names, arguments and
 * results as the local CLI and MCP (research/m8/plan.md). Reads come from
 * the Vault's snapshot (`entities`); writes are ops the Vault sequences and
 * broadcasts as the agent's own device (`agent-<name>`), whole-field values
 * as the apps send them, so a device merges them like any remote edit (M2).
 * A body change is preceded by a `revision` op (reason `agent`, M8-5).
 */

import {
  between, coerce, dailyBody, dailyId, dailyTemplateId, formatNumber, headingLinkMarkdown, inlineTags, isISODate, isTagsProperty,
  linkMarkdown, merge, normalizedBody, PAGE_REF, pageFromMarkdown, plainLine, propDisplay, propIsEmpty, propNumber, propStrings,
  PROP_TYPES, quoted, splitTitle, tagValues, titleOf, uuid7, yamlKey, yamlValue,
  type PageRef, type PropDef, type PropType, type PropValue,
} from "./markdown";
import type { Op } from "./validate";

export type ErrorCode = "not_found" | "ambiguous" | "read_only" | "invalid" | "conflict";

export class ToolError extends Error {
  constructor(public code: ErrorCode, message: string, public data?: unknown) {
    super(message);
  }
}

/** One page in the snapshot: its latest fields and their clocks. */
export interface PageRec {
  id: string;
  f: Record<string, unknown>;
  clocks: Record<string, string>;
}

/** What a tool may do with the Vault (implemented by the Durable Object). */
export interface AgentContext {
  /** The token's name, and the device its ops carry (`agent-<slug>`). */
  name: string;
  device: string;
  canWrite: boolean;
  /** Every page that isn't deleted for good (trashed ones too). */
  pages: Map<string, PageRec>;
  /** An HLC newer than every clock in `after` and than the Vault's last agent clock. */
  hlc(after: Record<string, string>[]): string;
  /** Sequences ops (as this agent) and broadcasts them to every device. */
  write(ops: Op[]): void;
  /** The body a page had at `ms` (from the op log), or null when the log no longer has it. */
  bodyAt(pageId: string, ms: number): string | null;
  /** Today's ISO date where the agent is (Cloudflare's guess from its IP), else UTC. */
  today: string;
}

// MARK: - The contract's tool list (MCP `tools/list` reads this)

type Schema = Record<string, unknown>;
const str = (description: string): Schema => ({ type: "string", description });
const int = (description: string): Schema => ({ type: "integer", description });

export interface ToolDef { name: string; description: string; inputSchema: Schema; writes: boolean }

export const TOOLS: ToolDef[] = [
  {
    name: "search", writes: false,
    description: "Search pages: words match titles, bodies and property values (any case); #tag matches inline tags and a Tags property.",
    inputSchema: { type: "object", properties: { query: str("Words and #tags"), limit: int("At most this many results (default 20)") }, required: ["query"] },
  },
  {
    name: "read_page", writes: false,
    description: "Read one page by id or title: its properties and markdown body ([[Title|p:id]] links, @ISO dates).",
    inputSchema: {
      type: "object",
      properties: { id: str("The page id"), title: str("The page title (any case); several matches return the candidates"),
        format: { type: "string", enum: ["markdown", "json"], description: "markdown: also front matter + body (default)" } },
    },
  },
  {
    name: "list_tree", writes: false,
    description: "The page tree (no collection rows): pages under parentId (default the top level), depth levels deep.",
    inputSchema: { type: "object", properties: { parentId: str("A page id; omit for the top level"), depth: int("1 to 5 (default 1)") } },
  },
  {
    name: "create_page", writes: true,
    description: "Create a page from a title or from markdown (front matter becomes properties). kind: note or collection.",
    inputSchema: {
      type: "object",
      properties: { title: str("The title"), markdown: str("The page's markdown, front matter allowed"), parentId: str("The parent page or collection"),
        kind: { type: "string", enum: ["note", "collection"] } },
    },
  },
  {
    name: "update_page", writes: true,
    description: "Change a page's body: body (the whole new body; merged paragraph by paragraph with edits made since baseUpdated when given), append (lines added at the end), or replace ({find, with}: the first match).",
    inputSchema: {
      type: "object",
      properties: {
        id: str("The page id"), body: str("The whole new body"), baseUpdated: str("The `updated` you read the page at"),
        append: str("Lines to add at the end"),
        replace: { type: "object", properties: { find: { type: "string" }, with: { type: "string" } }, required: ["find", "with"] },
      },
      required: ["id"],
    },
  },
  {
    name: "set_property", writes: true,
    description: "Set one property (typed by the collection's column or the vault's property of that name); value null removes it.",
    inputSchema: { type: "object", properties: { id: str("The page id"), name: str("The property name"), value: { description: "The value, or null" } }, required: ["id", "name", "value"] },
  },
  {
    name: "query_collection", writes: false,
    description: "A collection's rows as a view shows them (view by id or name, default the first), or with your own filters and sort.",
    inputSchema: {
      type: "object",
      properties: {
        id: str("The collection's page id"), view: str("A view id or name"),
        filters: { type: "array", items: { type: "object", properties: { key: { type: "string" }, op: { type: "string" }, value: { type: "string" } }, required: ["key", "op"] } },
        match: { type: "string", enum: ["all", "any"] },
        sort: { type: "object", properties: { key: { type: "string" }, descending: { type: "boolean" } }, required: ["key"] },
      },
      required: ["id"],
    },
  },
  {
    name: "append_daily", writes: true,
    description: "Add lines to a day's daily note (made from the daily template when it doesn't exist).",
    inputSchema: { type: "object", properties: { text: str("Lines to add"), date: str("ISO day, default today") }, required: ["text"] },
  },
  {
    name: "list_tags", writes: false,
    description: "Every tag (inline #tags and Tags properties) with how many pages have it.",
    inputSchema: { type: "object", properties: {} },
  },
  {
    name: "import", writes: true,
    description: "Bulk import markdown files (Obsidian vault, Notion export): front matter becomes properties, folders parent pages, [[links]] resolve, embeds become attachments (base64), a Notion CSV a collection. dryRun reports without writing. Up to 200 files and 50 MB per call; a path imported before is skipped.",
    inputSchema: {
      type: "object",
      properties: {
        files: { type: "array", items: { type: "object", properties: { path: { type: "string" }, markdown: { type: "string" } }, required: ["path", "markdown"] } },
        attachments: { type: "array", items: { type: "object", properties: { path: { type: "string" }, base64: { type: "string" } }, required: ["path", "base64"] } },
        parentId: str("Import under this page"), dryRun: { type: "boolean" },
      },
      required: ["files"],
    },
  },
];

export const TOOL_NAMES = new Set(TOOLS.map((t) => t.name));

// MARK: - Reading the snapshot

const s = (v: unknown): string | null => (typeof v === "string" ? v : null);

class Vault {
  constructor(readonly ctx: AgentContext) {}

  get(id: string): PageRec | undefined { return this.ctx.pages.get(id); }

  live(p: PageRec | undefined): p is PageRec { return !!p && (p.f.trashedAt === null || p.f.trashedAt === undefined); }

  kind(p: PageRec): string { return s(p.f.kind) ?? "note"; }
  body(p: PageRec): string { return s(p.f.body) ?? ""; }
  title(p: PageRec): string { return titleOf(this.body(p)); }
  shownTitle(p: PageRec): string { return this.title(p) || "Untitled"; }
  parent(p: PageRec): string | null { return s(p.f.parentId); }
  sortKey(p: PageRec): string { return s(p.f.sortKey) ?? ""; }

  /** When the body last changed (the app's `updatedAt`): its clock's wall time. */
  updatedMs(p: PageRec): number {
    const c = p.clocks.body ?? p.clocks.createdAt ?? "";
    const n = Number(c.slice(0, 16));
    return Number.isFinite(n) && n > 0 ? n : typeof p.f.createdAt === "number" ? p.f.createdAt : 0;
  }
  updated(p: PageRec): string { return new Date(this.updatedMs(p)).toISOString(); }

  schema(p: PageRec): PropDef[] | null {
    if (this.kind(p) !== "collection") return null;
    const v = p.f.schema;
    return Array.isArray(v) ? (v.filter((d) => d && typeof d === "object" && typeof d.key === "string" && typeof d.name === "string") as PropDef[]) : [];
  }

  /** The collection a row is in (its parent's schema), or null for a loose page. */
  rowSchema(p: PageRec): PropDef[] | null {
    const parent = this.parent(p);
    const pp = parent ? this.get(parent) : undefined;
    return pp ? this.schema(pp) : null;
  }

  rawProps(p: PageRec): Map<string, PropValue> {
    const out = new Map<string, PropValue>();
    for (const [k, v] of Object.entries(p.f)) {
      if (!k.startsWith("props.") || !v || typeof v !== "object") continue;
      const pv = v as PropValue;
      if (PROP_TYPES.includes(pv.type)) out.set(k.slice(6), { type: pv.type, value: pv.value ?? null });
    }
    return out;
  }

  /** Properties by name, typed and ordered as the page shows them (a row: its columns'). */
  props(p: PageRec): [string, PropValue][] {
    const raw = this.rawProps(p);
    const schema = this.rowSchema(p);
    if (schema) return schema.filter((d) => raw.has(d.key)).map((d) => [d.name, coerce(raw.get(d.key)!, d.type)]);
    const order = (Array.isArray(p.f.propOrder) ? (p.f.propOrder as string[]) : []).filter((k) => raw.has(k));
    const rest = [...raw.keys()].filter((k) => !order.includes(k)).sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));
    return [...order, ...rest].map((k) => [k, raw.get(k)!]);
  }

  /** Property values as JSON (page links as `[[Title|p:id]]` strings). */
  propsJSON(p: PageRec): Record<string, unknown> {
    return Object.fromEntries(this.props(p).filter(([k]) => k !== SOURCE_PROP).map(([k, v]) => [k, v.value]));
  }

  tags(p: PageRec): string[] {
    const seen = new Set<string>();
    const out: string[] = [];
    const add = (t: string) => { if (!seen.has(t.toLowerCase())) { seen.add(t.toLowerCase()); out.push(t); } };
    inlineTags(this.body(p)).forEach(add);
    for (const [name, v] of this.props(p)) if (isTagsProperty(name)) tagValues(v).forEach(add);
    return out;
  }

  ancestors(p: PageRec): PageRec[] {
    const out: PageRec[] = [];
    const seen = new Set([p.id]);
    let cur = this.parent(p);
    while (cur && !seen.has(cur)) {
      seen.add(cur);
      const pp = this.get(cur);
      if (!pp) break;
      out.unshift(pp);
      cur = this.parent(pp);
    }
    return out;
  }

  /** "Essays › On writing slowly": the page's ancestors and its own title. */
  path(p: PageRec): string {
    return [...this.ancestors(p), p].map((x) => this.shownTitle(x)).join(" › ");
  }

  /** Live pages a person reads (no templates, saved searches). */
  readable(): PageRec[] {
    return [...this.ctx.pages.values()].filter((p) => this.live(p) && !["template", "search"].includes(this.kind(p)));
  }

  children(parentId: string | null, kinds = ["note", "collection"]): PageRec[] {
    return [...this.ctx.pages.values()]
      .filter((p) => this.live(p) && this.parent(p) === parentId && kinds.includes(this.kind(p)))
      .sort((a, b) => (this.sortKey(a) < this.sortKey(b) ? -1 : this.sortKey(a) > this.sortKey(b) ? 1 : a.id < b.id ? -1 : 1));
  }

  /** Live pages by lowercased title and alias (`Store.titleIndex`): newest first wins. */
  titleIndex(): Map<string, PageRef> {
    const out = new Map<string, PageRef>();
    const rows = [...this.ctx.pages.values()]
      .filter((p) => this.live(p) && ["note", "collection", "daily"].includes(this.kind(p)) && this.title(p) !== "")
      .sort((a, b) => this.updatedMs(b) - this.updatedMs(a));
    for (const p of rows) if (!out.has(this.title(p).toLowerCase())) out.set(this.title(p).toLowerCase(), { id: p.id, title: this.title(p) });
    for (const p of rows) {
      for (const [name, v] of this.props(p)) {
        if (name.toLowerCase() !== "aliases") continue;
        for (const a of propStrings(v)) if (!out.has(a.toLowerCase())) out.set(a.toLowerCase(), { id: p.id, title: this.title(p) });
      }
    }
    return out;
  }

  /** Property names in use and their types (`Store.registry`): columns count double. */
  registry(): Map<string, PropType> {
    const acc = new Map<string, { name: string; types: Map<PropType, number> }>();
    const note = (name: string, type: PropType, w: number) => {
      const k = name.toLowerCase();
      const a = acc.get(k) ?? { name, types: new Map() };
      a.types.set(type, (a.types.get(type) ?? 0) + w);
      acc.set(k, a);
    };
    for (const p of this.ctx.pages.values()) {
      if (!this.live(p)) continue;
      const schema = this.schema(p);
      if (schema) schema.forEach((d) => note(d.name, d.type, 2));
      if (this.kind(p) === "template" || this.rowSchema(p)) continue;
      for (const [k, v] of this.rawProps(p)) note(k, v.type, 1);
    }
    const out = new Map<string, PropType>();
    for (const a of acc.values()) {
      const best = [...a.types].sort((x, y) => y[1] - x[1])[0];
      if (best) out.set(a.name, best[0]);
    }
    return out;
  }

  find(args: { id?: unknown; title?: unknown }): PageRec {
    if (typeof args.id === "string" && args.id) {
      const p = this.get(args.id);
      if (!p || this.kind(p) === "search") throw new ToolError("not_found", `No page with id ${args.id}`);
      return p;
    }
    if (typeof args.title !== "string" || !args.title.trim()) throw new ToolError("invalid", "Give an id or a title");
    const want = args.title.trim().normalize("NFC").toLowerCase();
    let hits = this.readable().filter((p) => this.title(p).toLowerCase() === want);
    if (!hits.length) {
      hits = this.readable().filter((p) => this.props(p).some(([n, v]) => n.toLowerCase() === "aliases" && propStrings(v).some((a) => a.toLowerCase() === want)));
    }
    if (!hits.length) throw new ToolError("not_found", `No page titled “${args.title}”`);
    if (hits.length > 1) {
      throw new ToolError("ambiguous", `${hits.length} pages are titled “${args.title}”`,
        { candidates: hits.map((p) => ({ id: p.id, title: this.title(p), path: this.path(p) })) });
    }
    return hits[0];
  }
}

/** Where a re-import finds the file a page came from (M8-6): a property m8-a's import also writes. */
export const SOURCE_PROP = "source";

// MARK: - Writing

/** Every synced page field, as a device's create op carries them (`Page.syncFields()`). */
function createFields(f: {
  parentId: string | null; sortKey: string; kind: string; body: string; createdAt: number; dailyDate?: string | null;
  schema?: unknown; views?: unknown; propOrder?: string[] | null; icon?: string | null; iconColor?: string | null;
  font?: string | null; width?: string | null; props?: Map<string, PropValue>;
}): Record<string, unknown> {
  const out: Record<string, unknown> = {
    parentId: f.parentId, sortKey: f.sortKey, kind: f.kind, body: f.body, icon: f.icon ?? null, iconColor: f.iconColor ?? null,
    font: f.font ?? null, width: f.width ?? null, printTemplate: null, pinned: false, createdAt: f.createdAt, trashedAt: null,
    dailyDate: f.dailyDate ?? null, schema: f.schema ?? null, views: f.views ?? null, share: null, propOrder: f.propOrder ?? null, query: null,
  };
  for (const [k, v] of f.props ?? []) out["props." + k] = { type: v.type, value: v.value };
  return out;
}

class Writer {
  ops: Op[] = [];
  /** Pages this call made or changed, as the snapshot will hold them (later steps of the same call read them). */
  constructor(readonly v: Vault, readonly hlc: string, readonly now: number) {}

  private op(entity: string, id: string, fields: Record<string, unknown>) {
    this.ops.push({ opId: crypto.randomUUID().toLowerCase(), entity, id, fields, hlc: this.hlc, device: this.v.ctx.device });
  }

  /** A page op, also folded into the in-memory snapshot. */
  page(id: string, fields: Record<string, unknown>) {
    this.op("page", id, fields);
    const p = this.v.ctx.pages.get(id) ?? { id, f: {}, clocks: {} };
    for (const [k, val] of Object.entries(fields)) {
      p.f[k] = val;
      p.clocks[k] = this.hlc;
    }
    this.v.ctx.pages.set(id, p);
  }

  /** M8-5: the body before an agent changes it, kept on every device (Revert To). */
  revision(pageId: string, body: string) {
    if (!body) return;
    this.op("revision", crypto.randomUUID().toLowerCase(), { pageId, body, at: this.now, reason: "agent", device: this.v.ctx.device });
  }

  /** A body change, after its revision. */
  setBody(p: PageRec, body: string) {
    const old = this.v.body(p);
    const next = normalizedBody(body);
    if (next === old) return false;
    this.revision(p.id, old);
    this.page(p.id, { body: next });
    return true;
  }
}

function clamp(n: unknown, lo: number, hi: number, dflt: number): number {
  const x = typeof n === "number" && Number.isFinite(n) ? Math.floor(n) : dflt;
  return Math.max(lo, Math.min(hi, x));
}

function need(args: Record<string, unknown>, key: string): string {
  const v = args[key];
  if (typeof v !== "string" || !v) throw new ToolError("invalid", `\`${key}\` is required`);
  return v;
}

function endAfter(text: string, add: string): string {
  const t = add.replace(/^\n+/, "");
  if (!t) return text;
  return text === "" ? t : text + (text.endsWith("\n") ? "" : "\n") + t;
}

// MARK: - Tools

export async function runTool(ctx: AgentContext, tool: string, args: Record<string, unknown>): Promise<unknown> {
  const v = new Vault(ctx);
  const def = TOOLS.find((t) => t.name === tool);
  if (tool === "export") throw new ToolError("invalid", "export is only offered locally (the bit command on your Mac)");
  if (!def) throw new ToolError("invalid", `Unknown tool ${tool}`);
  if (def.writes && !ctx.canWrite && !(tool === "import" && args.dryRun === true)) {
    throw new ToolError("read_only", `The token “${ctx.name}” can only read`);
  }
  switch (tool) {
    case "search": return search(v, args);
    case "read_page": return readPage(v, args);
    case "list_tree": return listTree(v, args);
    case "list_tags": return listTags(v);
    case "query_collection": return queryCollection(v, args);
    case "create_page": return createPage(v, args);
    case "update_page": return updatePage(v, args);
    case "set_property": return setProperty(v, args);
    case "append_daily": return appendDaily(v, args);
    case "import": return importFiles(v, args);
  }
  throw new ToolError("invalid", `Unknown tool ${tool}`);
}

function commit(v: Vault, w: Writer) {
  if (w.ops.length) v.ctx.write(w.ops);
}

function writer(v: Vault, touched: (PageRec | undefined)[]): Writer {
  return new Writer(v, v.ctx.hlc(touched.filter((p): p is PageRec => !!p).map((p) => p.clocks)), Date.now());
}

function search(v: Vault, args: Record<string, unknown>) {
  const query = need(args, "query").normalize("NFC");
  const limit = clamp(args.limit, 1, 100, 20);
  const words = query.split(/\s+/).filter((x) => x);
  const tags = words.filter((w) => w.startsWith("#") && w.length > 1).map((w) => w.slice(1).toLowerCase());
  const terms = words.filter((w) => !w.startsWith("#")).map((w) => w.toLowerCase());
  if (!terms.length && !tags.length) return [];
  const hits: { p: PageRec; titleHit: boolean; snippet: string }[] = [];
  for (const p of v.readable()) {
    if (tags.length) {
      const mine = v.tags(p).map((t) => t.toLowerCase());
      if (!tags.every((t) => mine.some((m) => m === t || m.startsWith(t + "/")))) continue;
    }
    const title = v.title(p).toLowerCase();
    const body = v.body(p).toLowerCase();
    const props = v.props(p).filter(([n]) => n !== SOURCE_PROP);
    const propText = props.map(([n, x]) => `${n}: ${propDisplay(x)}`.toLowerCase());
    if (!terms.every((t) => title.includes(t) || body.includes(t) || propText.some((x) => x.includes(t)))) continue;
    hits.push({ p, titleHit: terms.length > 0 && terms.every((t) => title.includes(t)), snippet: snippet(v, p, terms, props) });
  }
  hits.sort((a, b) => Number(b.titleHit) - Number(a.titleHit) || v.updatedMs(b.p) - v.updatedMs(a.p));
  return hits.slice(0, limit).map(({ p, snippet }) => ({
    id: p.id, title: v.title(p), path: v.path(p), snippet, kind: v.kind(p), updated: v.updated(p),
  }));
}

function snippet(v: Vault, p: PageRec, terms: string[], props: [string, PropValue][]): string {
  const cut = (x: string) => (x.length > 160 ? x.slice(0, 160) + "…" : x);
  const lines = v.body(p).split("\n").slice(1).map(plainLine).map((l) => l.trim()).filter((l) => l);
  if (terms.length) {
    const line = lines.find((l) => terms.some((t) => l.toLowerCase().includes(t)));
    if (line) {
      const at = Math.max(0, line.toLowerCase().indexOf(terms.find((t) => line.toLowerCase().includes(t))!) - 40);
      return cut((at > 0 ? "…" : "") + line.slice(at));
    }
    const prop = props.find(([n, x]) => terms.some((t) => `${n}: ${propDisplay(x)}`.toLowerCase().includes(t)));
    if (prop) return cut(`${prop[0]}: ${propDisplay(prop[1])}`);
  }
  return cut(lines.join(" "));
}

/** Front matter as a bit export writes it (`MarkdownExporter.frontMatter`), so it reads back as the same page. */
function frontMatter(v: Vault, p: PageRec): string {
  const lines = ["---", `id: ${p.id}`, `title: ${quoted(v.shownTitle(p))}`];
  if (v.kind(p) !== "note") lines.push(`kind: ${v.kind(p)}`);
  if (s(p.f.dailyDate)) lines.push(`date: ${p.f.dailyDate}`);
  if (typeof p.f.createdAt === "number") lines.push(`created: ${new Date(p.f.createdAt).toISOString().replace(/\.\d{3}Z$/, "Z")}`);
  lines.push(`updated: ${v.updated(p).replace(/\.\d{3}Z$/, "Z")}`);
  for (const k of ["icon", "iconColor", "font", "width"] as const) if (s(p.f[k])) lines.push(`${k === "iconColor" ? "color" : k}: ${p.f[k]}`);
  if (p.f.pinned === true) lines.push("pinned: true");
  for (const [name, x] of v.props(p)) {
    if (name === SOURCE_PROP || (propIsEmpty(x) && x.type !== "checkbox")) continue;
    lines.push(`${yamlKey(name)}: ${yamlValue(x)}`);
  }
  lines.push("---");
  return lines.join("\n") + "\n";
}

function pageJSON(v: Vault, p: PageRec, markdown: boolean) {
  const out: Record<string, unknown> = {
    id: p.id, title: v.title(p), path: v.path(p), kind: v.kind(p), parentId: v.parent(p), props: v.propsJSON(p), body: v.body(p),
  };
  if (markdown) out.markdown = frontMatter(v, p) + v.body(p);
  out.updated = v.updated(p);
  if (!v.live(p)) out.trashed = true;
  return out;
}

function readPage(v: Vault, args: Record<string, unknown>) {
  const p = v.find(args);
  return pageJSON(v, p, args.format !== "json");
}

function listTree(v: Vault, args: Record<string, unknown>) {
  const parentId = typeof args.parentId === "string" && args.parentId ? args.parentId : null;
  if (parentId && !v.live(v.get(parentId))) throw new ToolError("not_found", `No page with id ${parentId}`);
  const depth = clamp(args.depth, 1, 5, 1);
  const level = (pid: string | null, d: number): unknown[] => {
    // Collection rows stay out of the tree (M4-22).
    const parent = pid ? v.get(pid) : undefined;
    if (parent && v.kind(parent) === "collection") return [];
    return v.children(pid).map((p) => {
      const node: Record<string, unknown> = { id: p.id, title: v.title(p), kind: v.kind(p) };
      if (d > 1) {
        const kids = level(p.id, d - 1);
        if (kids.length) node.children = kids;
      }
      return node;
    });
  };
  return level(parentId, depth);
}

function listTags(v: Vault) {
  const counts = new Map<string, { tag: string; count: number }>();
  for (const p of v.readable()) {
    for (const t of v.tags(p)) {
      const c = counts.get(t.toLowerCase()) ?? { tag: t, count: 0 };
      c.count++;
      counts.set(t.toLowerCase(), c);
    }
  }
  return [...counts.values()].sort((a, b) => b.count - a.count || a.tag.localeCompare(b.tag));
}

// MARK: Collections

interface View { id: string; name?: string; kind: string; sort?: { key: string; descending: boolean }; filters: Filter[]; match?: string; visible?: string[] }
interface Filter { key: string; op: string; value?: string }

const VIEW_KINDS = ["table", "list", "gallery", "calendar"];
const defaultViews = (): View[] => VIEW_KINDS.map((k) => ({ id: k, kind: k, filters: [] }));

/** `CollectionView.complete`. */
function views(p: PageRec): View[] {
  const raw = Array.isArray(p.f.views) ? (p.f.views as View[]).filter((x) => x && typeof x.id === "string") : [];
  if (!raw.length) return defaultViews();
  const all = raw.map((x) => ({ ...x, kind: VIEW_KINDS.includes(x.kind) ? x.kind : "table", filters: Array.isArray(x.filters) ? x.filters : [] }));
  if (all.some((x) => x.name)) return all;
  for (const k of VIEW_KINDS) if (!all.some((x) => x.kind === k)) all.push({ id: k, kind: k, filters: [] });
  return all;
}

function addDays(iso: string, n: number): string {
  const [y, m, d] = iso.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d + n)).toISOString().slice(0, 10);
}

/** `CollectionViews.matches`, for a row's typed value. */
function matches(f: Filter, value: PropValue | null, type: PropType, today: string, done: boolean): boolean {
  const empty = value ? propIsEmpty(value) : true;
  const want = (f.value ?? "").toLowerCase();
  switch (f.op) {
    case "isEmpty": return empty;
    case "isNotEmpty": return !empty;
    case "checked": return value?.value === true;
    case "unchecked": return value?.value !== true;
  }
  if (type === "number") {
    const n = value ? propNumber(value) : null;
    if (n === null) return f.op === "isNot";
    const x = f.value !== undefined ? propNumber({ type: "text", value: f.value }) : null;
    if (x === null) return true;
    return ({ is: n === x, isNot: n !== x, lessThan: n < x, greaterThan: n > x, lessOrEqual: n <= x, greaterOrEqual: n >= x } as Record<string, boolean>)[f.op] ?? true;
  }
  if (type === "date") {
    const d = typeof value?.value === "string" && isISODate(value.value.slice(0, 10)) ? value.value.slice(0, 10) : null;
    if (!d) return f.op === "isNot";
    switch (f.op) {
      case "is": return d === f.value;
      case "isNot": return d !== f.value;
      case "before": return f.value ? d < f.value : true;
      case "after": return f.value ? d > f.value : true;
      case "today": return d === today;
      case "past": return d < today;
      case "next7Days": return d >= today && d <= addDays(today, 7);
      case "thisWeek": {
        const wd = new Date(today + "T12:00:00Z").getUTCDay();
        const start = addDays(today, -wd);
        return d >= start && d < addDays(start, 7);
      }
      case "overdue": return d < today && !done;
      default: return true;
    }
  }
  if (type === "multi") {
    const has = value ? propStrings(value).some((x) => x.toLowerCase() === want) : false;
    return f.op === "is" || f.op === "contains" ? has : !has;
  }
  if (type === "page") {
    const id = f.value ? PAGE_REF.exec(f.value)?.[2] ?? f.value : "";
    return value ? propStrings(value).some((x) => PAGE_REF.exec(x)?.[2] === id) : false;
  }
  const t = (value ? propDisplay(value) : "").toLowerCase();
  switch (f.op) {
    case "is": return t === want;
    case "isNot": return t !== want;
    case "contains": return !want || t.includes(want);
    case "doesNotContain": return !want || !t.includes(want);
    default: return true;
  }
}

function queryCollection(v: Vault, args: Record<string, unknown>) {
  const c = v.find({ id: need(args, "id") });
  const schema = v.schema(c);
  if (!schema) throw new ToolError("invalid", `${v.shownTitle(c)} isn't a collection`);
  const all = views(c);
  let view = all[0];
  if (typeof args.view === "string" && args.view) {
    const want = args.view.toLowerCase();
    const found = all.find((x) => x.id === args.view) ?? all.find((x) => (x.name ?? x.kind).toLowerCase() === want);
    if (!found) throw new ToolError("not_found", `No view “${args.view}”; views: ${all.map((x) => x.name ?? x.kind).join(", ")}`);
    view = found;
  }
  const keyOf = (k: string): string | null => {
    if (k.toLowerCase() === "title" || ["created", "updated"].includes(k)) return k.toLowerCase();
    return schema.find((d) => d.key === k)?.key ?? schema.find((d) => d.name.toLowerCase() === k.toLowerCase())?.key ?? null;
  };
  let filters = view.filters;
  let match = view.match === "any" ? "any" : "all";
  let sort = view.sort;
  if (Array.isArray(args.filters)) {
    filters = (args.filters as Filter[]).map((f) => {
      const key = typeof f?.key === "string" ? keyOf(f.key) : null;
      if (!key) throw new ToolError("invalid", `No column “${f?.key}”; columns: ${schema.map((d) => d.name).join(", ")}`);
      return { key, op: String(f.op), value: f.value === undefined || f.value === null ? undefined : String(f.value) };
    });
    if (args.match === "any" || args.match === "all") match = args.match;
  }
  if (args.sort && typeof args.sort === "object") {
    const so = args.sort as { key?: unknown; descending?: unknown };
    const key = typeof so.key === "string" ? keyOf(so.key) : null;
    if (!key) throw new ToolError("invalid", `No column “${so.key}” to sort by`);
    sort = { key, descending: so.descending === true };
  }
  const defs = new Map(schema.map((d) => [d.key, d]));
  const done = (row: PageRec) => {
    const raw = v.rawProps(row);
    return schema.some((d) => {
      const x = raw.get(d.key);
      if (!x) return false;
      if (d.type === "checkbox") return d.name.toLowerCase() === "done" && x.value === true;
      return d.type === "select" && d.name.toLowerCase() === "status" && propDisplay(x).toLowerCase() === "done";
    });
  };
  const valueOf = (row: PageRec, key: string): PropValue | null => {
    if (key === "title") return { type: "text", value: v.title(row) };
    const d = defs.get(key);
    const x = v.rawProps(row).get(key);
    return d && x ? coerce(x, d.type) : null;
  };
  let rows = v.children(c.id, ["note"]);
  const usable = filters.filter((f) => f.key === "title" || defs.has(f.key));
  if (usable.length) {
    rows = rows.filter((row) => {
      const hit = (f: Filter) => matches(f, valueOf(row, f.key), f.key === "title" ? "text" : defs.get(f.key)!.type, v.ctx.today, done(row));
      return match === "any" ? usable.some(hit) : usable.every(hit);
    });
  }
  if (sort) {
    const key = sort.key;
    const sortValue = (row: PageRec): string | number | null => {
      if (key === "created") return typeof row.f.createdAt === "number" ? row.f.createdAt : 0;
      if (key === "updated") return v.updatedMs(row);
      const x = valueOf(row, key);
      if (!x || (propIsEmpty(x) && x.type !== "checkbox")) return null;
      if (x.type === "number") return propNumber(x);
      if (x.type === "checkbox") return x.value === true ? 1 : 0;
      return propDisplay(x).toLowerCase();
    };
    rows = [...rows].sort((a, b) => {
      const x = sortValue(a), y = sortValue(b);
      if (x === y) return 0;
      if (x === null) return 1;   // empty values last, both ways
      if (y === null) return -1;
      const order = typeof x === "number" && typeof y === "number" ? x - y : String(x).localeCompare(String(y), undefined, { numeric: true });
      return sort!.descending ? -order : order;
    });
  }
  const columns = view.visible ? schema.filter((d) => view.visible!.includes(d.key)) : schema;
  return {
    view: { id: view.id, name: view.name ?? view.kind[0].toUpperCase() + view.kind.slice(1) },
    columns: columns.map((d) => ({ key: d.key, name: d.name, type: d.type, ...(d.options?.length ? { options: d.options } : {}) })),
    rows: rows.map((row) => {
      const raw = v.rawProps(row);
      const props: Record<string, unknown> = {};
      for (const d of columns) {
        const x = raw.get(d.key);
        if (x) props[d.name] = coerce(x, d.type).value;
      }
      return { id: row.id, title: v.title(row), props };
    }),
  };
}

// MARK: Writes

/** Properties for a new page under `parentId`: a collection's column keys (names matched any case), else by name. */
function placeProps(v: Vault, parentId: string | null, named: { name: string; value: PropValue }[]) {
  const parent = parentId ? v.get(parentId) : undefined;
  const schema = parent ? v.schema(parent) : null;
  const props = new Map<string, PropValue>();
  const order: string[] = [];
  for (const { name, value } of named) {
    if ([...props.keys()].some((k) => k === name)) continue;
    const def = schema?.find((d) => d.name.toLowerCase() === name.toLowerCase());
    if (def) props.set(def.key, coerce(value, def.type));
    else { props.set(name, value); order.push(name); }
  }
  return { props, propOrder: !schema && order.length ? order : null };
}

function typesFor(v: Vault, parentId: string | null): Map<string, PropType> {
  const parent = parentId ? v.get(parentId) : undefined;
  const schema = parent ? v.schema(parent) : null;
  return schema ? new Map(schema.map((d) => [d.name, d.type])) : v.registry();
}

function checkParent(v: Vault, parentId: unknown): string | null {
  if (parentId === undefined || parentId === null || parentId === "") return null;
  if (typeof parentId !== "string") throw new ToolError("invalid", "`parentId` must be a page id");
  const p = v.get(parentId);
  if (!v.live(p) || !["note", "collection"].includes(v.kind(p))) throw new ToolError("not_found", `No page with id ${parentId}`);
  return parentId;
}

function endKey(v: Vault, parentId: string | null): string {
  const kids = v.children(parentId);
  return between(kids.length ? v.sortKey(kids[kids.length - 1]) : null, null);
}

function starterSchema(): PropDef[] {
  const key = () => "k" + [...crypto.getRandomValues(new Uint8Array(6))].map((b) => "abcdefghijklmnopqrstuvwxyz0123456789"[b % 36]).join("");
  return [
    { key: key(), name: "Status", type: "select", options: ["Not started", "In progress", "Done"] },
    { key: key(), name: "Date", type: "date", options: [] },
  ];
}

function createPage(v: Vault, args: Record<string, unknown>) {
  const parentId = checkParent(v, args.parentId);
  const kind = args.kind === undefined || args.kind === null ? "note" : args.kind;
  if (kind !== "note" && kind !== "collection") throw new ToolError("invalid", "`kind` is note or collection");
  let body: string;
  let named: { name: string; value: PropValue }[] = [];
  let extra: { icon?: string; iconColor?: string; font?: string; width?: string } = {};
  if (typeof args.markdown === "string") {
    const index = v.titleIndex();
    const t = typeof args.title === "string" ? args.title : null;
    const imported = pageFromMarkdown(args.markdown, t, typesFor(v, parentId), (x) => index.get(x.toLowerCase()) ?? null);
    body = imported.body;
    named = imported.props;
    extra = imported;
  } else if (typeof args.title === "string") {
    body = args.title.trim() ? `# ${args.title.trim().replace(/\n/g, " ")}\n` : "";
  } else {
    throw new ToolError("invalid", "Give a title or markdown");
  }
  const w = writer(v, [parentId ? v.get(parentId) : undefined]);
  const id = uuid7(w.now);
  const { props, propOrder } = placeProps(v, parentId, named);
  const text = normalizedBody(body);
  w.page(id, createFields({
    parentId, sortKey: endKey(v, parentId), kind, body: text, createdAt: w.now, props, propOrder,
    schema: kind === "collection" ? starterSchema() : null, views: kind === "collection" ? defaultViews() : null,
    icon: extra.icon, iconColor: extra.iconColor, font: extra.font, width: extra.width,
  }));
  commit(v, w);
  return { id, title: titleOf(text) };
}

function updatePage(v: Vault, args: Record<string, unknown>) {
  const p = v.find({ id: need(args, "id") });
  if (!["note", "collection", "daily", "template"].includes(v.kind(p))) throw new ToolError("invalid", "That page has no body to change");
  const modes = ["body", "append", "replace"].filter((k) => args[k] !== undefined && args[k] !== null);
  if (modes.length !== 1) throw new ToolError("invalid", "Give exactly one of body, append or replace");
  const current = v.body(p);
  let next: string;
  let merged = false;
  if (modes[0] === "body") {
    if (typeof args.body !== "string") throw new ToolError("invalid", "`body` must be a string");
    next = normalizedBody(args.body);
    if (args.baseUpdated !== undefined && args.baseUpdated !== null) {
      const ms = typeof args.baseUpdated === "number" ? args.baseUpdated : Date.parse(String(args.baseUpdated));
      if (!Number.isFinite(ms)) throw new ToolError("invalid", "`baseUpdated` is the `updated` read_page returned");
      if (v.updatedMs(p) > ms) {
        // Edited since the agent read it: merge per paragraph, the agent's text winning a conflict (the loser is the revision).
        const base = v.ctx.bodyAt(p.id, ms);
        if (base === null) throw new ToolError("conflict", "The page changed since baseUpdated and that version is gone from the server: read it again");
        const m = merge(base, current, next, "remote");
        next = normalizedBody(m.text);
        merged = true;
      }
    }
  } else if (modes[0] === "append") {
    if (typeof args.append !== "string") throw new ToolError("invalid", "`append` must be a string");
    next = endAfter(current, args.append.normalize("NFC"));
  } else {
    const r = args.replace as { find?: unknown; with?: unknown };
    if (!r || typeof r.find !== "string" || !r.find || typeof r.with !== "string") throw new ToolError("invalid", "`replace` is {find, with}");
    const find = r.find.normalize("NFC");
    const at = current.indexOf(find);
    if (at < 0) throw new ToolError("not_found", "The text to replace isn't in the page");
    next = current.slice(0, at) + r.with.normalize("NFC") + current.slice(at + find.length);
  }
  const w = writer(v, [p]);
  if (w.setBody(p, next)) commit(v, w);
  return { id: p.id, updated: v.updated(v.get(p.id)!), merged };
}

/** A JSON value as a property of `type` (`PropValue.parse` for text). */
function typed(value: unknown, type: PropType, resolve: (t: string) => PageRef | null): PropValue {
  if (type === "checkbox") return coerce(typeof value === "boolean" ? { type, value } : { type: "text", value: String(value) }, type);
  if (type === "number") {
    const n = typeof value === "number" ? value : propNumber({ type: "text", value: String(value) });
    if (n === null) throw new ToolError("invalid", `“${value}” isn't a number`);
    return { type, value: n };
  }
  const strings = Array.isArray(value) ? value.map((x) => String(x)) : typeof value === "string" ? [value] : [String(value)];
  if (type === "multi") {
    const items = Array.isArray(value) ? strings : strings[0].split(",");
    return { type, value: items.map((x) => x.trim()).filter((x) => x) };
  }
  if (type === "page") {
    const refs: string[] = [];
    for (const x of strings) {
      const links = [...x.matchAll(/\[\[([^\]|\n]*)(?:\|p:([A-Za-z0-9_:.-]+))?\]\]/g)];
      for (const m of links.length ? links : [null]) {
        if (m && m[2]) { refs.push(m[0]); continue; }
        const t = (m ? m[1] : x).trim();
        const ref = t ? resolve(t) : null;
        if (!ref) throw new ToolError("not_found", `No page titled “${t}” to link`);
        refs.push(linkMarkdown(ref.id, ref.title));
      }
    }
    return { type, value: refs };
  }
  return { type, value: strings.join(", ").trim() };
}

/** A JSON value's type when nothing names one (`FrontMatter.infer`). */
function inferType(value: unknown, resolve: (t: string) => PageRef | null): PropType {
  if (typeof value === "boolean") return "checkbox";
  if (typeof value === "number") return "number";
  if (Array.isArray(value)) {
    const linkish = value.length > 0 && value.every((x) => typeof x === "string" && (PAGE_REF.test(x) || (/^\[\[.*\]\]$/.test(x) && resolve(x.slice(2, -2).split("|")[0].trim()))));
    return linkish ? "page" : "multi";
  }
  const t = String(value);
  if (isISODate(t)) return "date";
  if (/^https?:\/\/\S+$/.test(t)) return "url";
  if (PAGE_REF.test(t) || (/^\[\[[^\]]+\]\]$/.test(t) && resolve(t.slice(2, -2).split("|")[0].trim()))) return "page";
  return "text";
}

function setProperty(v: Vault, args: Record<string, unknown>) {
  const p = v.find({ id: need(args, "id") });
  const name = need(args, "name").normalize("NFC").trim();
  if (name.length > 80 || /[\u0000-\u001f]/.test(name)) throw new ToolError("invalid", "A property name is one line of at most 80 characters");
  if (!("value" in args)) throw new ToolError("invalid", "`value` is required (null removes the property)");
  const value = args.value;
  const index = v.titleIndex();
  const resolve = (t: string) => index.get(t.toLowerCase()) ?? null;
  const schema = v.rowSchema(p);
  const raw = v.rawProps(p);
  let key: string;
  let type: PropType;
  if (schema) {
    const def = schema.find((d) => d.name.toLowerCase() === name.toLowerCase());
    if (def) { key = def.key; type = def.type; }
    else { key = [...raw.keys()].find((k) => k.toLowerCase() === name.toLowerCase()) ?? name; type = raw.get(key)?.type ?? inferType(value, resolve); }
  } else {
    key = [...raw.keys()].find((k) => k.toLowerCase() === name.toLowerCase()) ?? name;
    const known = raw.get(key)?.type ?? [...v.registry()].find(([n]) => n.toLowerCase() === name.toLowerCase())?.[1];
    type = known ?? inferType(value, resolve);
  }
  const fields: Record<string, unknown> = {};
  if (value === null) {
    if (!raw.has(key)) return { id: p.id, props: v.propsJSON(p) };
    fields["props." + key] = null;
    if (!schema && Array.isArray(p.f.propOrder)) {
      const order = (p.f.propOrder as string[]).filter((k) => k !== key);
      fields.propOrder = order.length ? order : null;
    }
  } else {
    const pv = typed(value, type, resolve);
    fields["props." + key] = { type: pv.type, value: pv.value };
    if (!schema && !raw.has(key)) {
      // A loose page's grid order (3-2): a new property goes last.
      const order = Array.isArray(p.f.propOrder) ? (p.f.propOrder as string[]) : [...raw.keys()];
      fields.propOrder = [...order.filter((k) => k !== key), key];
    }
  }
  const w = writer(v, [p]);
  w.page(p.id, fields);
  // A removed value: the snapshot drops it (the op's `null` is what devices read).
  if (value === null) delete v.get(p.id)!.f["props." + key];
  commit(v, w);
  return { id: p.id, props: v.propsJSON(v.get(p.id)!) };
}

async function appendDaily(v: Vault, args: Record<string, unknown>) {
  const text = need(args, "text");
  const date = typeof args.date === "string" && args.date ? args.date : v.ctx.today;
  if (!isISODate(date)) throw new ToolError("invalid", "`date` is an ISO day like 2026-12-03");
  const id = await dailyId(date);
  const existing = v.get(id);
  const w = writer(v, [existing]);
  if (existing && v.kind(existing) === "daily") {
    if (!v.live(existing)) w.page(id, { trashedAt: null });
    w.setBody(existing, endAfter(v.body(existing), text.normalize("NFC")));
  } else {
    const template = v.get(await dailyTemplateId());
    const body = dailyBody(date, template && v.live(template) ? v.body(template) : null);
    w.page(id, createFields({ parentId: null, sortKey: date, kind: "daily", body: normalizedBody(endAfter(body, text.normalize("NFC"))), createdAt: w.now, dailyDate: date }));
  }
  commit(v, w);
  return { id, date };
}

// MARK: Import (M8-6)

export const MAX_IMPORT_FILES = 200;
export const MAX_IMPORT_BYTES = 50 * 1024 * 1024;
const MAX_ATTACHMENT_BYTES = 10 * 1024 * 1024;

const MIME: Record<string, string> = {
  png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp", heic: "image/heic", svg: "image/svg+xml",
  pdf: "application/pdf", tif: "image/tiff", tiff: "image/tiff", bmp: "image/bmp",
};

/** `Title 0123…(32 hex)` → `Title` (Notion's export names). */
export function notionName(name: string): string {
  return name.replace(/\s+[0-9a-f]{32}$/i, "");
}

const stripExt = (n: string) => n.replace(/\.[^./]+$/, "");
const baseName = (p: string) => p.slice(p.lastIndexOf("/") + 1);
const dirName = (p: string) => (p.includes("/") ? p.slice(0, p.lastIndexOf("/")) : "");
function normPath(p: string): string {
  const parts: string[] = [];
  for (const seg of p.replace(/\\/g, "/").split("/")) {
    if (seg === "" || seg === ".") continue;
    if (seg === "..") parts.pop();
    else parts.push(seg);
  }
  return parts.join("/");
}
function decodePath(p: string): string {
  try { return decodeURIComponent(p); } catch { return p; }
}

interface Planned {
  path: string;
  /** A folder's page has no file of its own unless a same-named `.md` gives it text. */
  folder: boolean;
  id: string;
  title: string;
  parentPath: string | null;
  text: string;
  csv?: string;
  skipped?: string;
  existingId?: string;
  /** A CSV database's columns, once made (its rows key their values by them). */
  schemaCache?: PropDef[];
}

function parseCSV(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [], cell = "", quotedCell = false, i = 0;
  const t = text.startsWith("﻿") ? text.slice(1) : text;
  while (i < t.length) {
    const c = t[i];
    if (quotedCell) {
      if (c === '"' && t[i + 1] === '"') { cell += '"'; i += 2; continue; }
      if (c === '"') { quotedCell = false; i++; continue; }
      cell += c; i++; continue;
    }
    if (c === '"') { quotedCell = true; i++; continue; }
    if (c === ",") { row.push(cell); cell = ""; i++; continue; }
    if (c === "\r") { i++; continue; }
    if (c === "\n") { row.push(cell); rows.push(row); row = []; cell = ""; i++; continue; }
    cell += c; i++;
  }
  if (cell !== "" || row.length) { row.push(cell); rows.push(row); }
  return rows.filter((r) => r.some((x) => x !== ""));
}

/** An attachment as the Vault sees it: the Worker decoded and stored it (R2) before the call. */
export interface StoredAttachment { path: string; sha: string; size: number; mime: string }

/**
 * Runs in the Worker before `import` reaches the Vault: decodes each
 * attachment, hashes it and (unless a dry run) stores it in R2, so the
 * Vault's call carries only hashes. Attachments over 10 MB aren't stored
 * (the result lists them; the embed stays as written).
 */
export async function prepareImport(args: Record<string, unknown>, put: ((sha: string, data: Uint8Array, mime: string) => Promise<void>) | null) {
  const list = Array.isArray(args.attachments) ? (args.attachments as { path?: unknown; base64?: unknown }[]) : [];
  if (list.length > MAX_IMPORT_FILES * 5) throw new ToolError("invalid", `At most ${MAX_IMPORT_FILES * 5} attachments per call`);
  const out: StoredAttachment[] = [];
  for (const a of list) {
    if (typeof a?.path !== "string" || typeof a.base64 !== "string") throw new ToolError("invalid", "Each attachment is {path, base64}");
    let data: Uint8Array;
    try { data = b64bytes(a.base64); } catch { throw new ToolError("invalid", `${a.path}: not base64`); }
    const ext = (/\.([^.]+)$/.exec(a.path)?.[1] ?? "").toLowerCase();
    const stored = { path: a.path, sha: await sha256hex(data), size: data.length, mime: MIME[ext] ?? "application/octet-stream" };
    // Only images and PDFs become attachments; anything else stays a name in the text.
    if (put && !args.dryRun && data.length <= MAX_ATTACHMENT_BYTES && MIME[ext]) await put(stored.sha, data, stored.mime);
    out.push(stored);
  }
  return { ...args, attachments: out };
}

function b64bytes(b64: string): Uint8Array {
  const bin = atob(b64.replace(/\s+/g, ""));
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function sha256hex(data: Uint8Array): Promise<string> {
  return [...new Uint8Array(await crypto.subtle.digest("SHA-256", data))].map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function importFiles(v: Vault, args: Record<string, unknown>) {
  if (!Array.isArray(args.files) || args.files.length === 0) throw new ToolError("invalid", "`files` is a list of {path, markdown}");
  const files = args.files as { path?: unknown; markdown?: unknown }[];
  const attachments = Array.isArray(args.attachments) ? (args.attachments as StoredAttachment[]) : [];
  if (files.length > MAX_IMPORT_FILES) throw new ToolError("invalid", `At most ${MAX_IMPORT_FILES} files per call; send the rest in another call`);
  let bytes = 0;
  for (const f of files) {
    if (typeof f?.path !== "string" || typeof f.markdown !== "string") throw new ToolError("invalid", "Each file is {path, markdown}");
    bytes += f.markdown.length;
  }
  for (const a of attachments) {
    if (typeof a?.path !== "string" || typeof a.sha !== "string") throw new ToolError("invalid", "Each attachment is {path, base64}");
    bytes += a.size;
  }
  if (bytes > MAX_IMPORT_BYTES) throw new ToolError("invalid", "At most 50 MB per call; send the rest in another call");
  const dryRun = args.dryRun === true;
  const rootParent = checkParent(v, args.parentId);

  // Pages already imported, by their source path (a re-import skips them).
  const imported = new Map<string, string>();
  for (const p of v.ctx.pages.values()) {
    if (!v.live(p)) continue;
    const src = v.rawProps(p).get(SOURCE_PROP);
    if (src && typeof src.value === "string") imported.set(src.value, p.id);
  }

  // 1. The pages: one per .md file, one per folder (a same-named .md gives it text), a Notion CSV for its folder.
  const md = new Map<string, string>();
  const csvs = new Map<string, string>();
  for (const f of files) {
    const path = normPath(f.path as string);
    const text = (f.markdown as string).replace(/\r\n/g, "\n");
    if (/\.csv$/i.test(path)) csvs.set(path, text);
    else md.set(path, text);
  }
  const plans = new Map<string, Planned>();
  const folderPaths = new Set<string>();
  for (const path of md.keys()) {
    for (let d = dirName(path); d; d = dirName(d)) folderPaths.add(d);
  }
  for (const csv of csvs.keys()) {
    const folder = stripExt(csv);
    if ([...md.keys()].some((p) => p.startsWith(folder + "/"))) folderPaths.add(folder);
    for (let d = dirName(folder); d; d = dirName(d)) folderPaths.add(d);
  }
  const now = Date.now();
  for (const d of [...folderPaths].sort()) {
    const own = md.get(d + ".md");
    plans.set(d, {
      path: own !== undefined ? d + ".md" : d, folder: true, id: uuid7(now), title: notionName(baseName(d)),
      parentPath: dirName(d) || null, text: own ?? "", csv: csvs.get(d + ".csv"),
    });
  }
  for (const [path, text] of md) {
    if (folderPaths.has(stripExt(path))) continue;   // the folder's own text
    plans.set(path, { path, folder: false, id: uuid7(now), title: notionName(stripExt(baseName(path))), parentPath: dirName(path) || null, text });
  }
  for (const p of plans.values()) {
    const prior = imported.get(p.path);
    if (prior) { p.existingId = prior; p.id = prior; p.skipped = "imported before"; }
  }

  // 2. Titles first (front matter, the first heading, else the file's name), so links resolve to pages of this import.
  const index = v.titleIndex();
  const byTitle = new Map<string, Planned>();
  const byPath = new Map<string, Planned>();
  for (const p of plans.values()) {
    const fm = pageFromMarkdown(p.text, p.title, new Map(), () => null);
    p.title = titleOf(normalizedBody(fm.body)) || p.title;
    byTitle.set(p.title.toLowerCase(), byTitle.get(p.title.toLowerCase()) ?? p);
    byPath.set(p.path.toLowerCase(), p);
    byPath.set(stripExt(p.path).toLowerCase(), p);
    for (const pr of fm.props) {
      if (pr.name.toLowerCase() === "aliases") for (const a of propStrings(pr.value)) if (!byTitle.has(a.toLowerCase())) byTitle.set(a.toLowerCase(), p);
    }
  }
  const resolveTitle = (t: string): PageRef | null => {
    const key = notionName(t.trim()).toLowerCase();
    const mine = byTitle.get(key) ?? byPath.get(key) ?? byPath.get(key.replace(/\.md$/, ""));
    if (mine) return { id: mine.id, title: mine.title };
    return index.get(key) ?? null;
  };

  // 3. Attachments by path (and by file name, as Obsidian embeds name them), hashed and stored by the Worker (`prepareImport`).
  const blobs = new Map<string, { sha: string; mime: string; name: string; tooBig: boolean }>();
  for (const a of attachments) {
    const path = normPath(a.path);
    const entry = { sha: a.sha, mime: a.mime, name: baseName(path), tooBig: a.size > MAX_ATTACHMENT_BYTES || !Object.values(MIME).includes(a.mime) };
    blobs.set(path.toLowerCase(), entry);
    if (!blobs.has(baseName(path).toLowerCase())) blobs.set(baseName(path).toLowerCase(), entry);
  }
  const usedBlobs = new Set<string>();

  // 4. Each page's body and properties.
  const results: Record<string, unknown>[] = [];
  const w = writer(v, rootParent ? [v.get(rootParent)] : []);
  const keys = new Map<string | null, string | null>();
  const orderOf = [...plans.values()].sort((a, b) => (a.path.split("/").length - b.path.split("/").length) || a.path.localeCompare(b.path, undefined, { numeric: true }));
  for (const p of orderOf) {
    const parentPlan = p.parentPath ? plans.get(p.parentPath) : undefined;
    const parentId = parentPlan ? parentPlan.id : rootParent;
    const resolved: string[] = [], unresolved: string[] = [];
    const attached: string[] = [];
    const rewrite = (body: string) => rewriteBody(body, dirName(p.path), resolveTitle, (target) => {
      const key = normPath((dirName(p.path) ? dirName(p.path) + "/" : "") + decodePath(target)).toLowerCase();
      const b = blobs.get(key) ?? blobs.get(baseName(decodePath(target)).toLowerCase());
      if (!b) return null;
      attached.push(b.name);
      if (b.tooBig) return null;
      usedBlobs.add(b.sha);
      return { sha: b.sha, name: b.name };
    }, resolved, unresolved);

    // A Notion database: its CSV's columns, and its rows' values by title.
    const parentRec = parentId ? v.get(parentId) : undefined;
    const parentCSV = parentPlan?.csv ? parseCSV(parentPlan.csv) : null;
    let types = parentPlan?.csv ? new Map<string, PropType>() : parentRec ? typesFor(v, parentId) : v.registry();
    const fm = pageFromMarkdown(p.text, p.title, types, (t) => {
      const r = resolveTitle(t);
      if (r) resolved.push(t); else unresolved.push(t);
      return r;
    });
    let named = fm.props;
    if (parentCSV && parentCSV.length > 1) {
      const header = parentCSV[0];
      const row = parentCSV.slice(1).find((r) => (r[0] ?? "").trim().toLowerCase() === p.title.toLowerCase());
      if (row) {
        const extra = header.slice(1).map((name, i) => ({ name: name.trim(), cell: (row[i + 1] ?? "").trim() })).filter((x) => x.name && x.cell);
        const fmNames = new Set(named.map((x) => x.name.toLowerCase()));
        for (const x of extra) if (!fmNames.has(x.name.toLowerCase())) named.push({ name: x.name, value: csvValue(x.cell, resolveTitle) });
      }
    }
    if (!p.existingId) named = [...named, { name: SOURCE_PROP, value: { type: "text", value: p.path } }];
    const body = normalizedBody(rewrite(fm.body));
    let schema: PropDef[] | null = null;
    if (p.csv) schema = csvSchema(p.csv, resolveTitle);
    const result: Record<string, unknown> = {
      path: p.path, title: titleOf(body) || p.title,
      props: Object.fromEntries(named.filter((x) => x.name !== SOURCE_PROP).map((x) => [x.name, x.value.value])),
      links: { resolved: [...new Set(resolved)], unresolved: [...new Set(unresolved)] }, attachments: [...new Set(attached)],
    };
    if (p.csv) result.kind = "collection";
    if (p.skipped) { result.id = p.existingId; result.skipped = p.skipped; results.push(result); continue; }
    if (!dryRun) result.id = p.id;
    results.push(result);
    if (dryRun) continue;
    // Props keyed by the parent's columns (a CSV's new columns, or an existing collection's).
    const parentSchema = parentPlan?.csv ? parentPlan.schemaCache ?? null : null;
    let placed: { props: Map<string, PropValue>; propOrder: string[] | null };
    if (parentSchema) {
      const props = new Map<string, PropValue>();
      for (const x of named) {
        const def = parentSchema.find((d: PropDef) => d.name.toLowerCase() === x.name.toLowerCase());
        if (def) props.set(def.key, coerce(x.value, def.type)); else if (!props.has(x.name)) props.set(x.name, x.value);
      }
      placed = { props, propOrder: null };
    } else {
      placed = placeProps(v, parentId, named);
    }
    if (!keys.has(parentId)) keys.set(parentId, v.children(parentId).at(-1) ? v.sortKey(v.children(parentId).at(-1)!) : null);
    const sortKey = between(keys.get(parentId) ?? null, null);
    keys.set(parentId, sortKey);
    const kind = p.csv ? "collection" : "note";
    if (schema) p.schemaCache = schema;
    w.page(p.id, createFields({
      parentId, sortKey, kind, body, createdAt: w.now, props: placed.props, propOrder: placed.propOrder,
      schema: kind === "collection" ? schema : null, views: kind === "collection" ? defaultViews() : null,
      icon: fm.icon, iconColor: fm.iconColor, font: fm.font, width: fm.width,
    }));
  }
  if (!dryRun) commit(v, w);
  return results;
}

function csvValue(cell: string, resolve: (t: string) => PageRef | null): PropValue {
  if (/^(yes|no)$/i.test(cell)) return { type: "checkbox", value: /^yes$/i.test(cell) };
  if (/^[-+]?\d+(\.\d+)?$/.test(cell)) return { type: "number", value: Number(cell) };
  if (isISODate(cell)) return { type: "date", value: cell };
  const d = Date.parse(cell);
  if (/^[A-Z][a-z]+ \d{1,2}, \d{4}/.test(cell) && Number.isFinite(d)) return { type: "date", value: new Date(d + 12 * 3_600_000).toISOString().slice(0, 10) };
  if (/^https?:\/\/\S+$/.test(cell)) return { type: "url", value: cell };
  return { type: "text", value: cell };
}

/** A Notion database's columns from its CSV header, typed by their values (the first column is the title). */
function csvSchema(csv: string, resolve: (t: string) => PageRef | null): PropDef[] {
  const rows = parseCSV(csv);
  if (!rows.length) return [];
  const key = () => "k" + [...crypto.getRandomValues(new Uint8Array(6))].map((b) => "abcdefghijklmnopqrstuvwxyz0123456789"[b % 36]).join("");
  return rows[0].slice(1).map((name, i) => {
    const cells = rows.slice(1).map((r) => (r[i + 1] ?? "").trim()).filter((x) => x);
    const types = new Set(cells.map((c) => csvValue(c, resolve).type));
    let type: PropType = types.size === 1 ? [...types][0] : "text";
    const distinct = [...new Set(cells)];
    if (type === "text" && cells.some((c) => c.includes(", "))) type = "multi";
    else if (type === "text" && cells.length >= 2 && distinct.length <= Math.max(2, cells.length / 2) && distinct.every((c) => c.length <= 40)) type = "select";
    const options = type === "select" ? distinct : type === "multi" ? [...new Set(cells.flatMap((c) => c.split(",").map((x) => x.trim())))] : [];
    return { key: key(), name: name.trim(), type, options };
  }).filter((d) => d.name);
}

/**
 * Links and embeds in an imported body (M8-6): Obsidian `[[Title]]`,
 * `[[Title|alias]]`, `[[Title#Heading]]`, Notion's `[Title](Title%20<hex>.md)`
 * → `[[Title|p:id]]` (heading links per M7-1); `![[a.png]]` and `![](a.png)`
 * → `![a.png](blob:<sha>)`. What finds nothing stays as written.
 */
function rewriteBody(body: string, dir: string, resolve: (t: string) => PageRef | null,
  blob: (target: string) => { sha: string; name: string } | null, resolved: string[], unresolved: string[]): string {
  let fence: string | null = null;
  return body.split("\n").map((line) => {
    const m = /^\s*(```+|~~~+)/.exec(line);
    if (fence) { if (m && m[1][0] === fence[0] && m[1].length >= fence.length) fence = null; return line; }
    if (m) { fence = m[1]; return line; }
    return line
      .replace(/!\[\[([^\]\n|]+)(?:\|([^\]\n]*))?\]\]/g, (all, target: string, size: string | undefined) => {
        const b = blob(target.trim());
        if (!b) return all;
        const width = size && /^\d{1,5}$/.test(size.trim()) ? `|${size.trim()}` : "";
        return `![${b.name}${width}](blob:${b.sha})`;
      })
      .replace(/!\[([^\]\n]*)\]\(([^)\n]+)\)/g, (all, alt: string, target: string) => {
        if (/^(blob:|https?:|data:)/.test(target)) return all;
        const b = blob(target.trim().replace(/^<|>$/g, ""));
        return b ? `![${alt || b.name}](blob:${b.sha})` : all;
      })
      .replace(/(?<!!)\[\[([^\]\n]+)\]\]/g, (all, inner: string) => {
        if (/\|p:[A-Za-z0-9_:.-]+(#[^\]]*)?$/.test(inner)) return all;   // already bit's
        const [target, alias] = inner.split("|");
        const [title, heading] = target.split("#");
        const ref = title.trim() ? resolve(title) : null;
        if (!ref) { unresolved.push(target.trim()); return all; }
        resolved.push(target.trim());
        if (heading && heading.trim()) return headingLinkMarkdown(ref.id, alias?.trim() || ref.title, heading.trim());
        return linkMarkdown(ref.id, alias?.trim() || ref.title);
      })
      .replace(/(?<!!)\[([^\]\n]+)\]\(([^)\n]+\.md)(#[^)\n]*)?\)/g, (all, text: string, target: string, anchor: string | undefined) => {
        if (/^https?:/.test(target)) return all;
        const name = notionName(stripExt(baseName(decodePath(target))));
        const ref = resolve(name);
        if (!ref) { unresolved.push(name); return all; }
        resolved.push(name);
        return anchor ? headingLinkMarkdown(ref.id, ref.title, decodePath(anchor.slice(1)).replace(/-/g, " ")) : linkMarkdown(ref.id, ref.title);
      });
  }).join("\n");
}

export { formatNumber, splitTitle };
