/**
 * The agent API's tools on the Worker (M8-4): the same names, arguments and
 * results as the local CLI and MCP (research/m8/plan.md). Reads come from
 * the Vault's snapshot (`entities`); writes are ops the Vault sequences and
 * broadcasts as the agent's own device (`agent-<name>`), whole-field values
 * as the apps send them, so a device merges them like any remote edit (M2).
 * A body change is preceded by a `revision` op (reason `agent`, M8-5), one
 * per burst (asks-3, `AGENT_BURST_MS`).
 */

import {
  agentRevisionId, between, coerce, parseFrontMatter, dailyBody, dailyId, dailyTemplateId, formatNumber, headingLinkMarkdown, inlineTags, isISODate, isTagsProperty,
  linkMarkdown, merge, normalizedBody, PAGE_REF, pageFromMarkdown, plainLine, propDisplay, propIsEmpty, propNumber, propStrings,
  PROP_TYPES, quoted, splitTitle, tagValues, titleOf, uuid7, yamlKey, yamlValue,
  type PageRef, type PropDef, type PropType, type PropValue,
} from "./markdown";
import type { Op } from "./validate";
import { importFiles } from "./import";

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

/** A snapshot row as the Durable Object stores it: JSON text. */
export type PageRow = { id: string; fields: string; clocks: string };

/** How the page table reads the snapshot (every row is a live, not deleted, page). */
export interface PageSource {
  one(id: string): PageRow | null;
  all(): Iterable<PageRow>;
  /** The pages whose `parentId` is `parentId` (null: none). */
  children(parentId: string | null): Iterable<PageRow>;
}

/** A stored page whose clocks are parsed only when read (a write, or `updated`). */
class StoredPage implements PageRec {
  private parsed: Record<string, string> | null = null;
  readonly f: Record<string, unknown>;
  constructor(readonly id: string, fields: string, private readonly raw: string) { this.f = JSON.parse(fields); }
  get clocks(): Record<string, string> { return (this.parsed ??= JSON.parse(this.raw) as Record<string, string>); }
  set clocks(value: Record<string, string>) { this.parsed = value; }
}

/**
 * The pages one call sees, read from the snapshot as the tools ask (perf audit,
 * Mac #11: every call parsed the whole vault first): a page by id, a parent's
 * children, or every page only for the tools that go through them all. Pages a
 * write makes or changes in the call are kept here and win over the stored rows.
 */
export class PageTable {
  private cache = new Map<string, PageRec | null>();
  private complete = false;
  constructor(private readonly source: PageSource) {}

  get(id: string): PageRec | undefined {
    const hit = this.cache.get(id);
    if (hit !== undefined || this.complete) return hit ?? undefined;
    const row = this.source.one(id);
    const p = row ? new StoredPage(row.id, row.fields, row.clocks) : null;
    this.cache.set(id, p);
    return p ?? undefined;
  }

  set(id: string, p: PageRec) { this.cache.set(id, p); }

  /** Every page (the whole snapshot is read once, on first use). */
  values(): PageRec[] {
    if (!this.complete) {
      for (const r of this.source.all()) if (!this.cache.get(r.id)) this.cache.set(r.id, new StoredPage(r.id, r.fields, r.clocks));
      this.complete = true;
    }
    return [...this.cache.values()].filter((p): p is PageRec => p !== null);
  }

  /** The pages under `parentId`, whatever their kind or state. */
  childrenOf(parentId: string | null): PageRec[] {
    const parentOf = (p: PageRec) => (typeof p.f.parentId === "string" ? p.f.parentId : null);
    if (this.complete) return this.values().filter((p) => parentOf(p) === parentId);
    const out = new Map<string, PageRec>();
    for (const r of this.source.children(parentId)) {
      const cached = this.cache.get(r.id);
      const p = cached ?? new StoredPage(r.id, r.fields, r.clocks);
      if (!cached) this.cache.set(r.id, p);
      if (parentOf(p) === parentId) out.set(p.id, p);
    }
    // Pages this call made or moved here that the stored rows don't have yet.
    for (const p of this.cache.values()) if (p && parentOf(p) === parentId) out.set(p.id, p);
    return [...out.values()];
  }
}

/** What a tool may do with the Vault (implemented by the Durable Object). */
export interface AgentContext {
  /** The token's name, and the device its ops carry (`agent-<slug>`). */
  name: string;
  device: string;
  canWrite: boolean;
  /** Every page that isn't deleted for good (trashed ones too), read as needed. */
  pages: PageTable;
  /** An HLC newer than every clock in `after` and than the Vault's last agent clock. */
  hlc(after: Record<string, string>[]): string;
  /** Sequences ops (as this agent) and broadcasts them to every device. */
  write(ops: Op[]): void;
  /** The body a page had at `ms` (the newest body op at or before it in the op log), or null when the log no longer has it. */
  bodyAt(pageId: string, ms: number): string | null;
  /** How many body versions of the page the op log has stamped in millisecond `ms`. */
  bodyVersionsAt(pageId: string, ms: number): number;
  /** The body the op stamped `hlc` set, or null when the log no longer has it. */
  bodyOf(pageId: string, hlc: string): string | null;
  /** Notes the body version (its clock) this agent was handed for a page: the base of its next `baseUpdated`. */
  handedOut(pageId: string, hlc: string): void;
  /** The body clock this agent was last handed for the page, or null. */
  lastHanded(pageId: string): string | null;
  /** The page's newest revision (by `at`) without its body, or null. */
  newestRevision(pageId: string): { at: number; reason: string; device: string } | null;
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

export class Vault {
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
  /** `updated`: ISO 8601 UTC with milliseconds, the body clock's wall time (agents pass it back as `baseUpdated`). */
  updated(p: PageRec): string { return new Date(this.updatedMs(p)).toISOString(); }
  /**
   * `updated` for a page whose body this agent now has (read or written): the exact version is
   * remembered, since a device clock running ahead stamps many versions in one millisecond
   * (`AgentTools.remember`, the local layer's bases).
   */
  handOut(p: PageRec): string {
    if (p.clocks.body) this.ctx.handedOut(p.id, p.clocks.body);
    return this.updated(p);
  }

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
    const rest = [...raw.keys()].filter((k) => !order.includes(k) && !isHidden(k)).sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));
    return [...order.filter((k) => !isHidden(k)), ...rest].map((k) => [k, raw.get(k)!]);
  }

  /** Property values as plain JSON (`PropValue.plain`): page links as `[[Title|p:id]]` strings. */
  propsJSON(p: PageRec): Record<string, unknown> {
    return Object.fromEntries(this.props(p).map(([k, v]) => [k, plain(v)]));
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
    return this.ctx.pages.childrenOf(parentId)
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
      for (const [k, v] of this.rawProps(p)) if (!isHidden(k)) note(k, v.type, 1);
    }
    const out = new Map<string, PropType>();
    for (const a of acc.values()) {
      const best = [...a.types].sort((x, y) => y[1] - x[1])[0];
      if (best) out.set(a.name, best[0]);
    }
    return out;
  }

  /** A page by `id` (plain, `p:id` or a whole `[[Title|p:id]]`) or by `title` (or a daily note's date, or an alias); live pages only. */
  find(args: { id?: unknown; title?: unknown }): PageRec {
    if (typeof args.id === "string" && args.id.trim()) {
      const id = pageId(args.id);
      const p = this.get(id);
      if (!this.live(p) || this.kind(p) === "search") throw new ToolError("not_found", `No page with id ${id}.`);
      return p;
    }
    if (typeof args.title !== "string" || !args.title.trim()) throw new ToolError("invalid", "Give an id or a title.");
    const title = args.title.normalize("NFC").trim();
    const want = title.toLowerCase();
    const pages = [...this.ctx.pages.values()].filter((p) => this.live(p) && !["template", "search"].includes(this.kind(p)));
    const exact = pages.filter((p) => this.title(p).toLowerCase() === want || p.f.dailyDate === title);
    const aliased = pages.filter((p) => this.props(p).some(([n, v]) => n.toLowerCase() === "aliases" && propStrings(v).some((a) => a.toLowerCase() === want)));
    const all = [...new Set([...exact, ...aliased])];
    if (!all.length) throw new ToolError("not_found", `No page titled “${title}”.`);
    // An exact title beats an alias.
    const pick = exact.length === 1 ? exact : all;
    if (pick.length > 1) {
      throw new ToolError("ambiguous", `${pick.length} pages are titled “${title}”; pass an id.`,
        { candidates: pick.map((p) => ({ id: p.id, title: this.shownTitle(p), path: this.path(p) })) });
    }
    return pick[0];
  }
}

/** An id as given: plain, `p:id`, or a whole `[[Title|p:id]]` link. */
function pageId(raw: string): string {
  const t = raw.trim();
  const m = PAGE_REF.exec(t);
  if (m) return m[2];
  return t.startsWith("p:") ? t.slice(2) : t;
}

/** `baseUpdated`: the ISO time `updated` gave (or ms since 1970). */
function parseUpdated(raw: unknown): number | null {
  const ms = typeof raw === "number" ? raw : typeof raw === "string" ? Date.parse(raw) : NaN;
  return Number.isFinite(ms) ? Math.floor(ms) : null;
}

/** A value as plain JSON for agents (`PropValue.plain`). */
export function plain(v: PropValue): unknown {
  switch (v.type) {
    case "number": return propNumber(v);
    case "checkbox": return v.value === true;
    case "multi": case "page": return propStrings(v);
    default: return v.value === null || v.value === undefined ? null : propDisplay(v);
  }
}

/** Where a re-import finds the file a page came from (M8-6): a property m8-a's import also writes. */
export const SOURCE_PROP = "_source";

/** Properties the grids, export and the registry leave out (`Page.isHidden`). */
export const isHidden = (key: string) => key === SOURCE_PROP;

// MARK: - Writing

/** Every synced page field, as a device's create op carries them (`Page.syncFields()`). */
export function createFields(f: {
  parentId: string | null; sortKey: string; kind: string; body: string; createdAt: number; dailyDate?: string | null;
  schema?: unknown; views?: unknown; propOrder?: string[] | null; icon?: string | null; iconColor?: string | null;
  font?: string | null; width?: string | null; props?: Map<string, PropValue>;
}): Record<string, unknown> {
  const out: Record<string, unknown> = {
    parentId: f.parentId, sortKey: f.sortKey, kind: f.kind, body: f.body, icon: f.icon ?? null, iconColor: f.iconColor ?? null,
    font: f.font ?? null, width: f.width ?? null, printTemplate: null, pinned: false, createdAt: f.createdAt, trashedAt: null,
    dailyDate: f.dailyDate ?? null, schema: f.schema ?? null, views: f.views ?? null, share: null, propOrder: f.propOrder ?? null, query: null,
    // M9-c: a new page's body was made from nothing.
    bodyVV: {},
  };
  for (const [k, v] of f.props ?? []) out["props." + k] = { type: v.type, value: v.value };
  return out;
}

/** How long an agent's burst of body changes keeps one revision (asks-3, `Store.agentBurst`). */
export const AGENT_BURST_MS = 10 * 60_000;

export class Writer {
  ops: Op[] = [];
  /** Pages this call already kept a revision of. */
  private revised = new Set<string>();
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
  revision(pageId: string, body: string, reason = "agent") {
    if (!body) return;
    // The body before an agent's edit is named by its text (as on devices): kept once however many keep it.
    const id = reason === "agent" ? agentRevisionId(pageId, body) : crypto.randomUUID().toLowerCase();
    this.op("revision", id, { pageId, body, at: this.now, reason, device: this.v.ctx.device });
  }

  /**
   * An agent's change that continues its burst keeps no revision (asks-3, `Store.continuesAgentBurst`):
   * the page's newest revision is this agent's, under `AGENT_BURST_MS` old, and nobody else changed
   * the body since the agent last did (the body's clock is still this agent's). That revision already
   * holds the body from before the burst.
   */
  private continuesBurst(p: PageRec): boolean {
    const device = this.v.ctx.device;
    if (this.revised.has(p.id)) return true;
    if (!p.clocks.body?.endsWith("-" + device)) return false;
    const newest = this.v.ctx.newestRevision(p.id);
    return !!newest && newest.reason === "agent" && newest.device === device && this.now - newest.at < AGENT_BURST_MS;
  }

  /** A body change, after its revision. */
  setBody(p: PageRec, body: string) {
    const old = this.v.body(p);
    const next = normalizedBody(body);
    if (next === old) return false;
    if (!this.continuesBurst(p)) {
      this.revision(p.id, old);
      this.revised.add(p.id);
    }
    // The body it was made from and that body's lineage (M9-c), so devices merge from what both had.
    const fields: Record<string, unknown> = { body: next, bodyVV: bodyLineage(p) };
    if (p.clocks.body) fields.bodyBase = p.clocks.body;
    this.page(p.id, fields);
    return true;
  }
}

/**
 * The full lineage of a page's current body (M9-c, `BodyLineage` in BitKit): the lineage stored
 * with it (when it came with that body), plus the body itself.
 */
export function bodyLineage(p: PageRec): Record<string, string> {
  const stored = p.clocks.bodyVV && p.clocks.bodyVV === p.clocks.body && typeof p.f.bodyVV === "object" && p.f.bodyVV !== null
    ? { ...(p.f.bodyVV as Record<string, string>) } : {};
  const clock = p.clocks.body;
  if (clock) {
    const node = clock.split("-").slice(2).join("-");
    if (!stored[node] || stored[node] < clock) stored[node] = clock;
  }
  return stored;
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

/** Lines added after the last line, one newline between (`AgentTools.appending`). */
function appending(text: string, body: string): string {
  const b = body !== "" && !body.endsWith("\n") ? body + "\n" : body;
  return b + (text.endsWith("\n") ? text : text + "\n");
}

/** A body sent back as read_page's markdown: our own front matter (an `id:` of this page) is dropped. */
function droppingOwnFrontMatter(text: string, id: string): string {
  const { fields, body } = parseFrontMatter(text);
  return fields.some((f) => f.key === "id" && f.value.k === "text" && f.value.s === id) ? body.replace(/^\n+/, "") : text;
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

export function commit(v: Vault, w: Writer) {
  if (w.ops.length) v.ctx.write(w.ops);
}

export function writer(v: Vault, touched: (PageRec | undefined)[]): Writer {
  return new Writer(v, v.ctx.hlc(touched.filter((p): p is PageRec => !!p).map((p) => p.clocks)), Date.now());
}

function search(v: Vault, args: Record<string, unknown>) {
  const query = need(args, "query").normalize("NFC");
  const limit = clamp(args.limit, 1, 200, 20);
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
    const props = v.props(p);
    const propText = props.map(([n, x]) => `${n}: ${propDisplay(x)}`.toLowerCase());
    if (!terms.every((t) => title.includes(t) || body.includes(t) || propText.some((x) => x.includes(t)))) continue;
    hits.push({ p, titleHit: terms.length > 0 && terms.every((t) => title.includes(t)), snippet: snippet(v, p, terms, props) });
  }
  hits.sort((a, b) => Number(b.titleHit) - Number(a.titleHit) || v.updatedMs(b.p) - v.updatedMs(a.p));
  return hits.slice(0, limit).map(({ p, snippet }) => ({
    id: p.id, title: v.shownTitle(p), path: v.path(p), snippet, kind: v.kind(p), updated: v.updated(p),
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
  lines.push(`updated: ${v.updated(p).replace(/\.\d+Z$/, "Z")}`);
  for (const k of ["icon", "iconColor", "font", "width"] as const) if (s(p.f[k])) lines.push(`${k === "iconColor" ? "color" : k}: ${p.f[k]}`);
  if (p.f.pinned === true) lines.push("pinned: true");
  for (const [name, x] of v.props(p)) {
    if (propIsEmpty(x) && x.type !== "checkbox") continue;
    lines.push(`${yamlKey(name)}: ${yamlValue(x)}`);
  }
  lines.push("---");
  return lines.join("\n") + "\n";
}

function pageJSON(v: Vault, p: PageRec, markdown: boolean) {
  const out: Record<string, unknown> = {
    id: p.id, title: v.shownTitle(p), path: v.path(p), kind: v.kind(p), parentId: v.parent(p), props: v.propsJSON(p), updated: v.updated(p),
  };
  if (s(p.f.dailyDate)) out.date = p.f.dailyDate;
  const schema = v.schema(p);
  if (schema) {
    out.columns = columnsJSON(schema);
    out.views = views(p).map((x) => ({ id: x.id, name: viewTitle(x), kind: x.kind }));
  }
  out.body = v.body(p);
  if (markdown) out.markdown = frontMatter(v, p) + v.body(p);
  return out;
}

function columnsJSON(schema: PropDef[]) {
  return schema.map((d) => ({ name: d.name, type: d.type, ...(d.type === "select" || d.type === "multi" ? { options: d.options ?? [] } : {}) }));
}

const viewTitle = (x: { name?: string; kind: string }) => x.name ?? x.kind[0].toUpperCase() + x.kind.slice(1);

function readPage(v: Vault, args: Record<string, unknown>) {
  const p = v.find(args);
  v.handOut(p);
  return pageJSON(v, p, args.format !== "json");
}

function listTree(v: Vault, args: Record<string, unknown>) {
  const parent = typeof args.parentId === "string" && args.parentId ? v.find({ id: args.parentId }) : null;
  if (parent && v.kind(parent) === "collection") throw new ToolError("invalid", "A collection's rows: use query_collection.");
  const depth = clamp(args.depth, 1, 5, 1);
  const level = (pid: string | null, d: number): unknown[] =>
    v.children(pid).map((p) => {
      const node: Record<string, unknown> = { id: p.id, title: v.shownTitle(p), kind: v.kind(p) };
      if (v.kind(p) === "collection") {
        // Rows stay out of the tree (M4-22): a count instead.
        node.rows = v.children(p.id).length;
      } else if (d < depth) {
        const kids = level(p.id, d + 1);
        if (kids.length) node.children = kids;
      }
      return node;
    });
  const parentId = parent?.id ?? null;
  return level(parentId, 1);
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
const FILTER_OPS = new Set(["is", "isNot", "isEmpty", "isNotEmpty", "checked", "unchecked", "contains", "doesNotContain", "lessThan", "greaterThan",
  "lessOrEqual", "greaterOrEqual", "before", "after", "today", "thisWeek", "past", "next7Days", "overdue"]);
export const defaultViews = (): View[] => VIEW_KINDS.map((k) => ({ id: k, kind: k, filters: [] }));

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
  const keyOf = (k: string): string => {
    if (["title", "created", "updated"].includes(k.toLowerCase())) return k.toLowerCase();
    const def = schema.find((d) => d.name.toLowerCase() === k.toLowerCase() || d.key === k);
    if (!def) throw new ToolError("invalid", `No column “${k}”; columns: ${schema.map((d) => d.name).join(", ")}.`);
    return def.key;
  };
  let view: View;
  if (args.filters !== undefined || args.sort !== undefined) {
    // Your own filters and sort: a table view of every column.
    view = { id: "table", kind: "table", filters: [] };
    for (const f of Array.isArray(args.filters) ? (args.filters as Record<string, unknown>[]) : []) {
      const prop = typeof f?.property === "string" ? f.property : typeof f?.key === "string" ? f.key : null;
      if (!prop || typeof f.op !== "string" || !FILTER_OPS.has(f.op)) throw new ToolError("invalid", "A filter is {property, op, value?}.");
      const value = typeof f.value === "string" ? f.value : typeof f.value === "number" ? formatNumber(f.value) : undefined;
      view.filters.push({ key: keyOf(prop), op: f.op, value });
    }
    if (args.match === "any" || args.match === "all") view.match = args.match;
    const so = args.sort as { property?: unknown; key?: unknown; descending?: unknown } | undefined;
    const prop = so ? (typeof so.property === "string" ? so.property : typeof so.key === "string" ? so.key : null) : null;
    if (prop) view.sort = { key: keyOf(prop), descending: so!.descending === true };
  } else if (typeof args.view === "string" && args.view) {
    const want = args.view.toLowerCase();
    const found = all.find((x) => x.id === args.view) ?? all.find((x) => viewTitle(x).toLowerCase() === want);
    if (!found) throw new ToolError("not_found", `No view “${args.view}”; views: ${all.map(viewTitle).join(", ")}.`);
    view = found;
  } else {
    view = all[0];
  }
  const filters = view.filters;
  const match = view.match === "any" ? "any" : "all";
  const sort = view.sort;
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
  return {
    columns: columnsJSON(schema), view: viewTitle(view),
    rows: rows.map((row) => {
      const raw = v.rawProps(row);
      const props: Record<string, unknown> = {};
      for (const d of schema) {
        const x = raw.get(d.key);
        if (x) props[d.name] = plain(coerce(x, d.type));
      }
      return { id: row.id, title: v.shownTitle(row), props };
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

export function typesFor(v: Vault, parentId: string | null): Map<string, PropType> {
  const parent = parentId ? v.get(parentId) : undefined;
  const schema = parent ? v.schema(parent) : null;
  return schema ? new Map(schema.map((d) => [d.name, d.type])) : v.registry();
}

export function checkParent(v: Vault, parentId: unknown): string | null {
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
  return { id, title: titleOf(text) || "Untitled", updated: v.handOut(v.get(id)!) };
}

function updatePage(v: Vault, args: Record<string, unknown>) {
  const p = v.find({ id: need(args, "id") });
  if (!["note", "collection", "daily", "template"].includes(v.kind(p))) throw new ToolError("invalid", "That page has no body to change");
  const modes = ["body", "append", "replace"].filter((k) => args[k] !== undefined && args[k] !== null);
  if (modes.length !== 1) throw new ToolError("invalid", "Give exactly one of body, append or replace");
  const current = v.body(p);
  let next: string;
  let merged = false;
  let conflicts = 0;
  let losing: string | null = null;
  if (modes[0] === "body") {
    if (typeof args.body !== "string") throw new ToolError("invalid", "`body` must be a string");
    next = normalizedBody(droppingOwnFrontMatter(args.body, p.id));
    if (args.baseUpdated !== undefined && args.baseUpdated !== null) {
      const base = parseUpdated(args.baseUpdated);
      if (base === null) throw new ToolError("invalid", "`baseUpdated` is the `updated` read_page returned");
      const now = v.updatedMs(p);
      const stale = () => new ToolError("conflict", `The page changed since ${args.baseUpdated} (now ${v.updated(p)}) and the server can't merge from that version; read it again.`);
      // The version this agent was handed in that millisecond, exactly: a device clock running ahead
      // stamps every version it makes in one millisecond until the wall clock catches up.
      const handed = v.ctx.lastHanded(p.id);
      const exact = handed !== null && Number(handed.slice(0, 16)) === base ? handed : null;
      // Otherwise two versions in one millisecond: which one the agent read is unknown.
      const ambiguous = exact === null && now >= base && v.ctx.bodyVersionsAt(p.id, base) > 1;
      const changed = exact !== null ? exact !== p.clocks.body : now > base || ambiguous;
      if (changed) {
        // Edited since the agent read it: merge per paragraph from the version it read (the op log
        // keeps it until compaction), yours winning a conflict (M1-8, M8-2); the agent's losing text is kept.
        const baseBody = exact !== null ? v.ctx.bodyOf(p.id, exact) : ambiguous ? null : v.ctx.bodyAt(p.id, base);
        if (baseBody === null) throw stale();
        const m = merge(baseBody, current, next, "local");
        if (m.conflicts > 0) losing = next;
        conflicts = m.conflicts;
        next = normalizedBody(m.text);
        merged = true;
      }
    }
  } else if (modes[0] === "append") {
    if (typeof args.append !== "string") throw new ToolError("invalid", "`append` must be a string");
    next = appending(args.append.normalize("NFC"), current);
  } else {
    const r = args.replace as { find?: unknown; with?: unknown };
    if (!r || typeof r.find !== "string" || !r.find || typeof r.with !== "string") throw new ToolError("invalid", "`replace` is {find, with}");
    const find = r.find.normalize("NFC");
    const at = current.indexOf(find);
    if (at < 0) throw new ToolError("not_found", "The text to replace isn't in the page");
    next = current.slice(0, at) + r.with.normalize("NFC") + current.slice(at + find.length);
  }
  const w = writer(v, [p]);
  if (losing !== null) w.revision(p.id, losing, "conflict");
  w.setBody(p, next);
  commit(v, w);
  const out: Record<string, unknown> = { id: p.id, updated: v.handOut(v.get(p.id)!), merged };
  if (conflicts > 0) out.conflicts = conflicts;
  return out;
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
  if (isHidden(name)) throw new ToolError("invalid", `“${name}” is reserved.`);
  if (schema) {
    const def = schema.find((d) => d.name.toLowerCase() === name.toLowerCase());
    if (!def) throw new ToolError("invalid", `“${v.shownTitle(v.get(v.parent(p)!)!)}” has no column “${name}”; columns: ${schema.map((d) => d.name).join(", ")}.`);
    key = def.key;
    type = def.type;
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
    if (!schema && !raw.has(key) && (Array.isArray(p.f.propOrder) || v.props(p).length > 0)) {
      // A loose page's grid order (3-2): a new property goes last.
      fields.propOrder = [...v.props(p).map(([k]) => k), key];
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
    w.setBody(existing, appending(text.normalize("NFC"), v.body(existing)));
  } else {
    const template = v.get(await dailyTemplateId());
    const body = dailyBody(date, template && v.live(template) ? v.body(template) : null);
    w.page(id, createFields({ parentId: null, sortKey: date, kind: "daily", body: normalizedBody(appending(text.normalize("NFC"), body)), createdAt: w.now, dailyDate: date }));
  }
  commit(v, w);
  return { id, date, updated: v.handOut(v.get(id)!) };
}

export { importFiles, prepareImport, MAX_IMPORT_FILES, MAX_IMPORT_BYTES, type StoredAttachment } from "./import";
