/**
 * `import` on the Worker (M8-6): many files in one call, by the rules in
 * Packages/BitKit/Tests/Fixtures/agent/RULES.md (the local import follows the
 * same rules; the fixtures' expected.json pins both). Folders become parent
 * pages, a Notion CSV a collection, front matter properties, wiki and
 * markdown links `[[Title|p:id]]`, embeds blobs; `dryRun` writes nothing;
 * a path imported before (`_source`) is skipped.
 */

import {
  checkParent, commit, createFields, defaultViews, plain, SOURCE_PROP, ToolError, typesFor, writer, type Vault,
} from "./agent";
import {
  between, coerce, headingLinkMarkdown, isISODate, linkMarkdown, normalizedBody, pageFromMarkdown, propStrings, titleOf, uuid7,
  type PageRef, type PropDef, type PropType, type PropValue,
} from "./markdown";

export const MAX_IMPORT_FILES = 200;
export const MAX_IMPORT_BYTES = 50 * 1024 * 1024;
/** RULES.md: an attachment over 50 MB counts as unresolved. */
const MAX_ATTACHMENT_BYTES = 50 * 1024 * 1024;

const MIME: Record<string, string> = {
  png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp", heic: "image/heic", heif: "image/heif",
  svg: "image/svg+xml", tif: "image/tiff", tiff: "image/tiff", bmp: "image/bmp", pdf: "application/pdf",
};

// MARK: - Attachments (in the Worker, before the Vault)

/** An attachment as the Vault sees it: the Worker decoded and stored it (R2) before the call. */
export interface StoredAttachment { path: string; sha: string; size: number; mime: string }

/**
 * Runs in the Worker before `import` reaches the Vault: decodes each
 * attachment, hashes it and (unless a dry run) stores it in R2, so the
 * Vault's call carries hashes, not megabytes of base64. Only images and
 * PDFs are stored; a stored blob no page refers to is collected after a week.
 */
export async function prepareImport(args: Record<string, unknown>, put: ((sha: string, data: Uint8Array, mime: string) => Promise<void>) | null) {
  const list = Array.isArray(args.attachments) ? (args.attachments as { path?: unknown; base64?: unknown }[]) : [];
  if (list.length > 1000) throw new ToolError("invalid", "At most 1000 attachments per call");
  const out: StoredAttachment[] = [];
  for (const a of list) {
    if (typeof a?.path !== "string" || typeof a.base64 !== "string") throw new ToolError("invalid", "Each attachment is {path, base64}");
    let data: Uint8Array;
    try { data = b64bytes(a.base64); } catch { throw new ToolError("invalid", `${a.path}: not base64`); }
    const ext = (/\.([^./]+)$/.exec(a.path)?.[1] ?? "").toLowerCase();
    const stored = { path: a.path, sha: await sha256hex(data), size: data.length, mime: MIME[ext] ?? "application/octet-stream" };
    if (put && args.dryRun !== true && data.length <= MAX_ATTACHMENT_BYTES && MIME[ext]) await put(stored.sha, data, stored.mime);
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

// MARK: - Paths and names

function normPath(p: string): string {
  const parts: string[] = [];
  for (const seg of p.normalize("NFC").replace(/\\/g, "/").split("/")) {
    if (seg === "" || seg === ".") continue;
    if (seg === "..") parts.pop();
    else parts.push(seg);
  }
  return parts.join("/");
}
const baseName = (p: string) => p.slice(p.lastIndexOf("/") + 1);
const dirName = (p: string) => (p.includes("/") ? p.slice(0, p.lastIndexOf("/")) : "");
const extOf = (p: string) => (/\.([^./]+)$/.exec(baseName(p))?.[1] ?? "").toLowerCase();
const stripExt = (n: string) => n.replace(/\.[^./]+$/, "");
const isPage = (p: string) => ["md", "markdown"].includes(extOf(p));
const hidden = (p: string) => p.split("/").some((seg) => seg.startsWith("."));
const join = (dir: string, rel: string) => normPath(dir ? dir + "/" + rel : rel);
function decode(s: string): string {
  try { return decodeURIComponent(s); } catch { return s; }
}

/** A name as shown: without its extension and without a Notion id (a space and 32 lowercase hex digits). */
export function displayName(fileOrFolder: string): string {
  return stripExt(baseName(fileOrFolder)).replace(/ [0-9a-f]{32}$/, "");
}
const notionId = (s: string) => / ([0-9a-f]{32})(?:\.[^./]+)?$/.exec(baseName(s))?.[1] ?? null;

/** Siblings by name: lowercase, code-point order, then by path. */
function byName(a: Node, b: Node): number {
  const x = a.name.toLowerCase(), y = b.name.toLowerCase();
  if (x !== y) return x < y ? -1 : 1;
  return a.source < b.source ? -1 : a.source > b.source ? 1 : 0;
}

// MARK: - CSV (a Notion database)

function parseCSV(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [], cell = "", quoted = false, i = 0;
  const t = text.startsWith("﻿") ? text.slice(1) : text;
  while (i < t.length) {
    const c = t[i];
    if (quoted) {
      if (c === '"' && t[i + 1] === '"') { cell += '"'; i += 2; continue; }
      if (c === '"') { quoted = false; i++; continue; }
      cell += c; i++; continue;
    }
    if (c === '"') { quoted = true; i++; continue; }
    if (c === ",") { row.push(cell); cell = ""; i++; continue; }
    if (c === "\r") { i++; continue; }
    if (c === "\n") { row.push(cell); rows.push(row); row = []; cell = ""; i++; continue; }
    cell += c; i++;
  }
  if (cell !== "" || row.length) { row.push(cell); rows.push(row); }
  return rows.filter((r) => r.some((x) => x.trim() !== ""));
}

const MONTHS = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"];

/** ISO `2026-12-03` (a time after it too), `2026/12/03`, Notion's `December 3, 2026` (a time after it dropped) → ISO, else null. */
function csvDate(s: string): string | null {
  let m = /^(\d{4})[-/](\d{2})[-/](\d{2})(?:[T ]\d{2}:\d{2}.*)?$/.exec(s);
  if (m && isISODate(`${m[1]}-${m[2]}-${m[3]}`)) return `${m[1]}-${m[2]}-${m[3]}`;
  m = /^([A-Za-z]+) (\d{1,2}), (\d{4})(?: .*)?$/.exec(s);
  if (m) {
    const mo = MONTHS.indexOf(m[1].toLowerCase()) + 1;
    const iso = `${m[3]}-${String(mo).padStart(2, "0")}-${m[2].padStart(2, "0")}`;
    if (mo > 0 && isISODate(iso)) return iso;
  }
  return null;
}

const csvNumber = (s: string) => (/^[-+]?(\d{1,3}(,\d{3})+|\d+)(\.\d+)?$/.test(s) ? Number(s.replace(/,/g, "")) : null);
const csvBool = (s: string) => (/^(yes|true)$/i.test(s) ? true : /^(no|false)$/i.test(s) ? false : null);

/** A column's type from its non-empty values (RULES.md "Columns", first match). */
function columnType(name: string, values: string[]): { type: PropType; options: string[] } {
  const firstSeen = (xs: string[]) => [...new Set(xs)];
  if (name.toLowerCase() === "tags") return { type: "multi", options: firstSeen(values.flatMap(splitMulti)) };
  if (!values.length) return { type: "text", options: [] };
  if (values.every((v) => csvNumber(v) !== null)) return { type: "number", options: [] };
  if (values.every((v) => csvDate(v) !== null)) return { type: "date", options: [] };
  if (values.every((v) => csvBool(v) !== null)) return { type: "checkbox", options: [] };
  if (values.every((v) => /^https?:\/\/\S+$/.test(v))) return { type: "url", options: [] };
  const short = values.every((v) => v.length <= 40);
  if (short && values.some((v) => v.includes(", "))) {
    const pieces = values.flatMap(splitMulti);
    if (new Set(pieces).size < pieces.length) return { type: "multi", options: firstSeen(pieces) };
  }
  if (short && !values.some((v) => v.includes(", ")) && new Set(values).size < values.length) return { type: "select", options: firstSeen(values) };
  return { type: "text", options: [] };
}

const splitMulti = (v: string) => v.split(",").map((x) => x.trim()).filter((x) => x);

function cellValue(cell: string, type: PropType): PropValue | null {
  const v = cell.trim();
  if (!v) return type === "checkbox" ? { type, value: false } : null;
  switch (type) {
    case "number": return { type, value: csvNumber(v) };
    case "date": return { type, value: csvDate(v) };
    case "checkbox": return { type, value: csvBool(v) === true };
    case "multi": return { type, value: splitMulti(v) };
    default: return { type, value: v };
  }
}

function newKey(): string {
  return "k" + [...crypto.getRandomValues(new Uint8Array(6))].map((b) => "abcdefghijklmnopqrstuvwxyz0123456789"[b % 36]).join("");
}

// MARK: - The plan

interface Node {
  /** `_source`: a file's path, a folder's `a/b/`, a CSV's path, a CSV row without a page `a/X.csv#3`. */
  source: string;
  /** What links name it by: a file's path, a folder's path, a CSV's path. */
  path: string;
  name: string;
  kind: "note" | "collection";
  text: string;
  parent: Node | null;
  children: Node[];
  /** A collection's CSV, its columns. */
  csv?: { header: string[]; rows: string[][]; schema: PropDef[] };
  /** A Notion row: its cells by column name. */
  cells?: Map<string, string>;
  id: string;
  existing?: string;
  title: string;
  aliases: string[];
}

interface Lists { links: { resolved: string[]; unresolved: string[] }; attachments: { resolved: string[]; unresolved: string[] } }

const add = (list: string[], x: string) => { if (!list.includes(x)) list.push(x); };

export async function importFiles(v: Vault, args: Record<string, unknown>) {
  if (!Array.isArray(args.files) || args.files.length === 0) throw new ToolError("invalid", "`files` is a list of {path, markdown}.");
  const files = args.files as { path?: unknown; markdown?: unknown }[];
  const attachments = Array.isArray(args.attachments) ? (args.attachments as StoredAttachment[]) : [];
  if (files.length > MAX_IMPORT_FILES) throw new ToolError("invalid", `At most ${MAX_IMPORT_FILES} files per call; send the rest in another call.`);
  let bytes = 0;
  for (const f of files) {
    if (typeof f?.path !== "string" || typeof f.markdown !== "string") throw new ToolError("invalid", "Each file is {path, markdown}.");
    bytes += f.markdown.length;
  }
  for (const a of attachments) bytes += a.size;
  if (bytes > MAX_IMPORT_BYTES) throw new ToolError("invalid", "At most 50 MB per call; send the rest in another call.");
  const dryRun = args.dryRun === true;
  const rootParent = checkParent(v, args.parentId);

  // Inputs (dot folders like .obsidian/ ignored).
  const pagesIn = new Map<string, string>();
  const csvIn = new Map<string, string>();
  for (const f of files) {
    const path = normPath(f.path as string);
    if (!path || hidden(path)) continue;
    const text = (f.markdown as string).replace(/\r\n?/g, "\n");
    if (isPage(path)) pagesIn.set(path, text);
    else if (extOf(path) === "csv") csvIn.set(path, text);
  }
  const blobs = attachments.map((a) => ({ ...a, path: normPath(a.path) })).filter((a) => a.path && !hidden(a.path));

  // Collections: `a/X.csv` (or `a/X_all.csv`, which wins) for the folder `a/X/`.
  const collections = new Map<string, Node>();
  for (const [path, text] of [...csvIn].sort(([a], [b]) => (a < b ? -1 : 1))) {
    const allVariant = /_all\.csv$/i.test(path);
    const folder = allVariant ? path.replace(/_all\.csv$/i, "") : stripExt(path);
    if (!allVariant && csvIn.has(folder + "_all.csv")) continue;
    const rows = parseCSV(text);
    const header = (rows[0] ?? []).map((h) => h.trim());
    const data = rows.slice(1);
    const schema: PropDef[] = header.slice(1).map((name, i) => {
      const t = columnType(name, data.map((r) => (r[i + 1] ?? "").trim()).filter((x) => x));
      return { key: newKey(), name, type: t.type, options: t.options };
    }).filter((d) => d.name);
    collections.set(folder, node({ source: path, path, name: displayName(folder), kind: "collection", text: "", csv: { header, rows: data, schema } }));
  }

  // Folder pages: a folder holding pages, unless a same-named .md beside it is its page.
  const nodes = new Map<string, Node>();   // by path (files, CSVs) and by folder path
  const folders = new Map<string, Node>();
  for (const [path, text] of pagesIn) nodes.set(path, node({ source: path, path, name: displayName(path), kind: "note", text }));
  const folderOf = (dir: string): Node | null => {
    if (!dir) return null;
    const c = collections.get(dir);
    if (c) return c;
    let f = folders.get(dir);
    if (f) return f;
    const own = nodes.get(dir + ".md") ?? nodes.get(dir + ".markdown");
    f = own ?? node({ source: dir + "/", path: dir, name: displayName(dir), kind: "note", text: "" });
    folders.set(dir, f);
    if (!own) nodes.set(dir + "/", f);
    return f;
  };
  for (const [path] of pagesIn) {
    const n = nodes.get(path)!;
    if (n.parent === null) n.parent = folderOf(dirName(path));
  }
  for (const [path] of pagesIn) nodes.get(path)!.parent = folderOf(dirName(path));
  for (const [folder, c] of collections) {
    nodes.set(c.path, c);
    c.parent = folderOf(dirName(folder));
  }
  for (const f of folders.values()) if (!pagesIn.has(f.path + ".md") && !pagesIn.has(f.path + ".markdown")) f.parent = folderOf(dirName(f.path));

  // A collection's rows: CSV order (a row without a page becomes one), then its folder's pages no row matched.
  for (const c of collections.values()) {
    const pages = [...nodes.values()].filter((n) => n.parent === c && n.kind === "note").sort(byName);
    const matched = new Set<Node>();
    c.csv!.rows.forEach((row, i) => {
      const title = (row[0] ?? "").trim();
      const cells = new Map(c.csv!.header.slice(1).map((h, j) => [h, (row[j + 1] ?? "").trim()]));
      let page = pages.find((p) => !matched.has(p) && p.name.toLowerCase() === title.toLowerCase());
      if (!page) {
        page = node({ source: `${c.source}#${i + 1}`, path: `${c.source}#${i + 1}`, name: title, kind: "note", text: `# ${title}\n` });
        page.parent = c;
        nodes.set(page.source, page);
      }
      page.cells = cells;
      matched.add(page);
      c.children.push(page);
    });
    for (const p of pages) if (!matched.has(p)) c.children.push(p);
  }
  for (const n of new Set(nodes.values())) if (n.parent && n.parent.kind !== "collection") n.parent.children.push(n);
  const top = [...new Set(nodes.values())].filter((n) => n.parent === null).sort(byName);
  for (const n of new Set(nodes.values())) if (n.kind === "note" && !(n.parent?.kind === "collection")) n.children.sort(byName);
  const order: Node[] = [];
  const walk = (n: Node) => { order.push(n); n.children.forEach(walk); };
  top.forEach(walk);

  // Pages already in the vault by `_source` are skipped (and links to them resolve).
  const imported = new Map<string, string>();
  for (const p of v.ctx.pages.values()) {
    if (!v.live(p)) continue;
    const src = v.rawProps(p).get(SOURCE_PROP);
    if (src && typeof src.value === "string" && !imported.has(src.value)) imported.set(src.value, p.id);
  }
  const now = Date.now();
  for (const n of order) {
    n.existing = imported.get(n.source);
    n.id = n.existing ?? uuid7(now);
  }

  // Titles and aliases first, so links between the imported pages resolve.
  for (const n of order) {
    if (n.kind === "collection") { n.title = n.name; continue; }
    const fm = pageFromMarkdown(n.text, n.name, new Map(), () => null);
    n.title = titleOf(normalizedBody(fm.body)) || n.name;
    n.aliases = fm.props.filter((x) => x.name.toLowerCase() === "aliases").flatMap((x) => propStrings(x.value));
  }
  const byPath = new Map<string, Node>();
  for (const n of order) {
    byPath.set(n.path.toLowerCase(), n);
    if (isPage(n.path)) byPath.set(stripExt(n.path).toLowerCase(), n);
  }
  const sortedByPath = [...order].sort((a, b) => (a.path < b.path ? -1 : 1));
  const vaultIndex = v.titleIndex();
  const pageTarget = (target: string, dir: string): Node | PageRef | null => {
    const t = target.trim();
    const cands = (p: string) => [p, p + ".md", p + ".markdown"].map((x) => x.toLowerCase());
    for (const base of [normPath(t), join(dir, t)]) for (const c of cands(base)) { const n = byPath.get(c); if (n) return n; }
    const stem = stripExt(baseName(t)).toLowerCase();
    const byFile = sortedByPath.find((n) => (isPage(n.path) || n.kind === "collection") && (stripExt(baseName(n.path)).toLowerCase() === stem || n.name.toLowerCase() === stem));
    if (byFile) return byFile;
    const lower = t.toLowerCase();
    const byTitle = order.find((n) => n.title.toLowerCase() === lower) ?? order.find((n) => n.aliases.some((a) => a.toLowerCase() === lower));
    if (byTitle) return byTitle;
    return vaultIndex.get(lower) ?? null;
  };
  const ref = (x: Node | PageRef): PageRef => ("source" in x ? { id: x.id, title: x.title } : x);
  const fileTarget = (target: string, dir: string) => {
    const t = normPath(target);
    const lowerName = baseName(t).toLowerCase();
    return blobs.find((b) => b.path === join(dir, target)) ?? blobs.find((b) => b.path === t)
      ?? [...blobs].sort((a, b) => (a.path < b.path ? -1 : 1)).find((b) => baseName(b.path).toLowerCase() === lowerName) ?? null;
  };

  // Each page's body and properties, then the ops.
  const w = writer(v, rootParent ? [v.get(rootParent)] : []);
  const lastKey = new Map<string, string | null>();
  const resultFiles: Record<string, unknown>[] = [];
  let created = 0, skipped = 0;
  for (const n of order) {
    const lists: Lists = { links: { resolved: [], unresolved: [] }, attachments: { resolved: [], unresolved: [] } };
    const dir = n.kind === "collection" || n.source.includes("#") ? dirName(n.path) : isPage(n.path) ? dirName(n.path) : n.path;
    const parentNode = n.parent;
    const parentId = parentNode ? parentNode.id : rootParent;
    let named: { name: string; value: PropValue }[] = [];
    let body: string;
    let settings: { icon?: string; iconColor?: string; font?: string; width?: string } = {};
    if (n.kind === "collection") {
      body = `# ${n.title}\n`;
    } else {
      const colTypes = parentNode?.csv ? new Map(parentNode.csv.schema.map((d) => [d.name, d.type])) : null;
      const types = colTypes ?? (parentNode ? new Map<string, PropType>() : rootParent ? typesFor(v, rootParent) : v.registry());
      const fm = pageFromMarkdown(n.text, n.name, types, (t) => { const r = pageTarget(t, dir); return r ? ref(r) : null; });
      settings = fm;
      named = fm.props;
      let text = fm.body;
      if (n.cells && parentNode?.csv) {
        text = dropColumnLines(text, parentNode.csv.schema.map((d) => d.name));
        for (const d of parentNode.csv.schema) {
          const val = cellValue(n.cells.get(d.name) ?? "", d.type);
          named = named.filter((x) => x.name.toLowerCase() !== d.name.toLowerCase());
          if (val && val.value !== null) named.push({ name: d.name, value: val });
        }
      }
      body = normalizedBody(rewrite(text, dir, n, pageTarget, ref, fileTarget, lists,
        (id) => order.find((x) => notionId(x.path) === id) ?? null, (p) => byPath.get(p.toLowerCase()) ?? null));
    }
    if (!n.existing) named.push({ name: SOURCE_PROP, value: { type: "text", value: n.source } });

    // Properties: a row's by its collection's columns, a loose page's by name.
    const schema = parentNode?.csv?.schema ?? (parentNode ? null : rootParent ? v.schema(v.get(rootParent)!) : null);
    const props = new Map<string, PropValue>();
    const propOrder: string[] = [];
    for (const { name, value } of named) {
      const def = schema?.find((d) => d.name.toLowerCase() === name.toLowerCase());
      if (def) { if (!props.has(def.key)) props.set(def.key, coerce(value, def.type)); continue; }
      if (props.has(name)) continue;
      props.set(name, value);
      if (!schema && name !== SOURCE_PROP) propOrder.push(name);
    }
    const shownProps: Record<string, unknown> = {};
    for (const { name } of named) {
      if (name === SOURCE_PROP) continue;
      const def = schema?.find((d) => d.name.toLowerCase() === name.toLowerCase());
      const val = props.get(def ? def.key : name);
      if (val) shownProps[def ? def.name : name] = plain(val);
    }
    const file: Record<string, unknown> = {
      path: n.source, parent: parentNode ? parentNode.source : null, kind: n.kind, title: n.title, props: shownProps,
      links: lists.links, attachments: lists.attachments,
    };
    if (n.csv) file.columns = n.csv.schema.map((d) => ({ name: d.name, type: d.type, options: d.options ?? [] }));
    if (n.existing) {
      file.id = n.existing;
      file.skipped = true;
      skipped++;
      resultFiles.push(file);
      continue;
    }
    created++;
    if (!dryRun) file.id = n.id;
    resultFiles.push(file);
    if (dryRun) continue;
    const pk = parentId ?? "";
    if (!lastKey.has(pk)) {
      const kids = v.children(parentId);
      lastKey.set(pk, kids.length ? v.sortKey(kids[kids.length - 1]) : null);
    }
    const sortKey = between(lastKey.get(pk) ?? null, null);
    lastKey.set(pk, sortKey);
    w.page(n.id, createFields({
      parentId, sortKey, kind: n.kind, body, createdAt: w.now, props, propOrder: propOrder.length ? propOrder : null,
      schema: n.csv ? n.csv.schema : null, views: n.kind === "collection" ? defaultViews() : null,
      icon: settings.icon, iconColor: settings.iconColor, font: settings.font, width: settings.width,
    }));
  }
  if (!dryRun) commit(v, w);
  return { dryRun, created, skipped, files: resultFiles };

  function node(n: Omit<Node, "parent" | "children" | "id" | "title" | "aliases">): Node {
    return { ...n, parent: null, children: [], id: "", title: n.name, aliases: [] };
  }
}

/** A Notion row page: the `Column: value` lines right after its title (blank lines skipped) are dropped, with one blank line after them. */
function dropColumnLines(body: string, columns: string[]): string {
  const lines = body.split("\n");
  if (!lines.length) return body;
  let i = 1;
  while (i < lines.length && lines[i].trim() === "") i++;
  const start = i;
  const names = columns.map((c) => c.toLowerCase());
  while (i < lines.length) {
    const m = /^([^:]+):\s?(.*)$/.exec(lines[i]);
    if (!m || !names.includes(m[1].trim().toLowerCase())) break;
    i++;
  }
  if (i === start) return body;
  if (i < lines.length && lines[i].trim() === "") i++;
  return [...lines.slice(0, start), ...lines.slice(i)].join("\n");
}

/**
 * Links and embeds in one page's body (RULES.md "Links"), outside fenced
 * code blocks and code spans.
 */
function rewrite(body: string, dir: string, self: Node,
  pageTarget: (t: string, dir: string) => Node | PageRef | null, ref: (x: Node | PageRef) => PageRef,
  fileTarget: (t: string, dir: string) => StoredAttachment | null, lists: Lists, notion: (id: string) => Node | null,
  exactPath: (path: string) => Node | null): string {
  const blob = (target: string, label: string | undefined, embedName?: string) => {
    const decoded = decode(target.trim());
    const b = fileTarget(decoded, dir);
    if (!b || b.size > MAX_ATTACHMENT_BYTES || !MIME[extOf(b.path)]) { add(lists.attachments.unresolved, decoded); return null; }
    add(lists.attachments.resolved, b.path);
    const width = label && /^\d{1,5}(x\d{1,5})?$/.test(label.trim()) ? `|${label.trim()}` : "";
    return `![${embedName || baseName(b.path)}${width}](blob:${b.sha})`;
  };
  const wiki = (embed: boolean, inner: string): string | null => {
    const raw = inner.replace(/\\\|/g, "|");
    if (/\|p:[A-Za-z0-9_:.-]+(#[^\]]*)?$/.test(raw)) return null;   // already bit's
    const bar = raw.indexOf("|");
    const target = bar < 0 ? raw : raw.slice(0, bar);
    const label = bar < 0 ? undefined : raw.slice(bar + 1).trim();
    const hash = target.indexOf("#");
    const pagePart = (hash < 0 ? target : target.slice(0, hash)).trim();
    let heading = hash < 0 ? "" : target.slice(hash + 1).replace(/\^.*$/, "").trim();
    if (heading.startsWith("^")) heading = "";
    const ext = extOf(pagePart);
    if (ext && !["md", "markdown", "csv"].includes(ext)) return blob(pagePart, label);
    const written = pagePart || "#" + heading;
    const found = pagePart ? pageTarget(pagePart, dir) : self;
    if (!found) { add(lists.links.unresolved, written); return null; }
    add(lists.links.resolved, written);
    const r = ref(found);
    const bang = embed ? "!" : "";
    if (heading) {
      if (label) return bang + `[[${label.replace(/\|/g, "-")}|p:${r.id}#${heading.replace(/\|/g, "-")}]]`;
      return bang + (pagePart ? headingLinkMarkdown(r.id, r.title, heading) : `[[${heading.replace(/\|/g, "-")}|p:${r.id}#${heading.replace(/\|/g, "-")}]]`);
    }
    return bang + linkMarkdown(r.id, label || r.title);
  };
  const outsideCode = (line: string, f: (s: string) => string) =>
    line.split(/(`+[^`]*`+)/).map((part, i) => (i % 2 === 1 ? part : f(part))).join("");

  let fence: string | null = null;
  return body.split("\n").map((line) => {
    const m = /^\s*(```+|~~~+)/.exec(line);
    if (fence) { if (m && m[1][0] === fence[0] && m[1].length >= fence.length) fence = null; return line; }
    if (m) { fence = m[1]; return line; }
    return outsideCode(line, (text) => text
      .replace(/(!?)\[\[((?:[^\]\n\\]|\\.)+)\]\]/g, (all, bang: string, inner: string) => wiki(bang === "!", inner) ?? all)
      .replace(/!\[([^\]\n]*)\]\(([^)\n]+)\)/g, (all, alt: string, target: string) => {
        const t = target.trim().replace(/^<|>$/g, "");
        if (/^(blob:|https?:|data:|mailto:|#)/i.test(t)) return all;
        return blob(t, undefined, alt) ?? all;
      })
      .replace(/(?<![!\]])\[([^\]\n]*)\]\(([^)\n]+)\)/g, (all, label: string, target: string) => {
        const t = target.trim().replace(/^<|>$/g, "");
        if (/^(blob:|https?:|mailto:|#|[a-z]+:)/i.test(t)) return all;
        const path = decode(t.replace(/#.*$/, ""));
        if (!["md", "markdown", "csv"].includes(extOf(path))) return all;
        const id = notionId(path);
        const found = exactPath(join(dir, path)) ?? exactPath(normPath(path)) ?? (id ? notion(id) : null);
        if (!found) { add(lists.links.unresolved, path); return all; }
        add(lists.links.resolved, path);
        const r = ref(found);
        return linkMarkdown(r.id, label.trim() || r.title);
      }));
  }).join("\n");
}
