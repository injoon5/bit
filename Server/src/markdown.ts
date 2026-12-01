/**
 * What the agent API (M8-4) needs of bit's markdown, ported from BitKit so
 * the Worker writes what a device would: the title rule (Q14), tags (M6-6),
 * front matter (M6-7), sibling sort keys, page ids, the paragraph merge (M1-8)
 * and daily-note bodies. The Worker never renders; this is only what the
 * tools need. Each function names its Swift original.
 */

// MARK: - Title rule (PageText)

/** The first line, and the rest from its newline on (`PageText.splitTitle`). */
export function splitTitle(s: string): { first: string; rest: string } {
  const nl = s.indexOf("\n");
  return nl < 0 ? { first: s, rest: "" } : { first: s.slice(0, nl), rest: s.slice(nl) };
}

/** `PageText.normalizedBody`: NFC, and the first line always starts with `# ` (an empty one stays empty). */
export function normalizedBody(raw: string): string {
  const body = raw.normalize("NFC");
  const { first, rest } = splitTitle(body);
  const hashes = /^#*/.exec(first)![0].length;
  const isMarker = hashes > 0 && hashes <= 6 && (first.length === hashes || first[hashes] === " " || first[hashes] === "\t");
  const content = first.replace(/^#+/, "").replace(/^[ \t]+/, "");
  const text = isMarker ? content : first;
  if (text.replace(/[ \t]/g, "") === "") return body;
  const normalized = "# " + text;
  return normalized === first ? body : normalized + rest;
}

/** Inline markers removed from one line, roughly `PageText.plain` (links keep their label). */
export function plainLine(line: string): string {
  return line
    .replace(/^#{1,6}[ \t]+/, "")
    .replace(/!?\[\[([^\]|\n]*)\|[^\]\n]*\]\]/g, "$1")
    .replace(/!?\[\[([^\]\n]*)\]\]/g, "$1")
    .replace(/!?\[([^\]\n]*)\]\([^)\n]*\)/g, "$1")
    .replace(/(\*\*|__|~~|==)(?=\S)(.+?)(?<=\S)\1/g, "$2")
    .replace(/(\*|_)(?=\S)(.+?)(?<=\S)\1/g, "$2")
    .replace(/`([^`\n]*)`/g, "$1")
    .replace(/(^|[^\p{L}\p{N}])@(\d{4}-\d{2}-\d{2})/gu, "$1$2");
}

/** `PageText.title(fromBody:)`: the first line without its markers. */
export function titleOf(body: string): string {
  return plainLine(splitTitle(body).first).trim();
}

/** `PageText.body(_:withTitle:)`. */
export function withTitle(body: string, title: string): string {
  const clean = title.replace(/\n/g, " ");
  return (clean ? "# " + clean : "") + splitTitle(body).rest;
}

/** `PageLink.markdown(id:title:)`: `[[Title|p:id]]`. */
export function linkMarkdown(id: string, title: string): string {
  const clean = title.replace(/\|/g, "-").replace(/\]\]/g, "] ]").replace(/\[\[/g, "[ [");
  return `[[${clean}|p:${id}]]`;
}

/** `PageLink.markdown(id:title:heading:)` (M7-1): `[[Title › Heading|p:id#Heading]]`. */
export function headingLinkMarkdown(id: string, title: string, heading: string): string {
  const h = heading.replace(/\n/g, " ").replace(/\|/g, "-").replace(/\]\]/g, "] ]").replace(/\[\[/g, "[ [").trim();
  const label = `${title} › ${h}`.replace(/\|/g, "-").replace(/\]\]/g, "] ]").replace(/\[\[/g, "[ [");
  return `[[${label}|p:${id}#${h}]]`;
}

export const PAGE_REF = /^\[\[([^\]|\n]*)\|p:([A-Za-z0-9_:.-]+)\]\]$/;

/** Lines of a body outside fenced code blocks, with inline code blanked (for tags and search snippets). */
function proseLines(body: string): string[] {
  const out: string[] = [];
  let fence: string | null = null;
  for (const line of body.split("\n")) {
    const m = /^\s*(```+|~~~+)/.exec(line);
    if (fence) {
      if (m && m[1][0] === fence[0] && m[1].length >= fence.length) fence = null;
      continue;
    }
    if (m) { fence = m[1]; continue; }
    out.push(line.replace(/`[^`\n]*`/g, (s) => " ".repeat(s.length)));
  }
  return out;
}

// MARK: - Tags (PageTags, M6-6)

/** Inline `#tags` of a body, once each (any case), as first written (`LineParser`: `#` after whitespace or `(`, a letter or `_`, then letters, digits, `_ - /`). */
export function inlineTags(body: string): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const line of proseLines(body)) {
    // Links and URLs are protected in the parser: their `#` is no tag.
    const text = line.replace(/!?\[\[[^\]\n]*\]\]/g, " ").replace(/\]\([^)\n]*\)/g, " ");
    for (const m of text.matchAll(/(^|[\s(])#([\p{L}_][\p{L}\p{N}_\-/]*)/gu)) {
      const t = m[2];
      if (!seen.has(t.toLowerCase())) { seen.add(t.toLowerCase()); out.push(t); }
    }
  }
  return out;
}

export function isTagsProperty(name: string): boolean {
  return name.toLowerCase() === "tags";
}

/** `PageTags.values`: a Tags property's tags (a leading `#` dropped). */
export function tagValues(v: PropValue): string[] {
  const strings = v.type === "multi" ? propStrings(v) : propDisplay(v).split(",").map((s) => s.trim());
  return strings.map((s) => (s.startsWith("#") ? s.slice(1) : s)).filter((s) => s.length > 0);
}

// MARK: - Properties (PropValue)

export type PropType = "text" | "number" | "date" | "select" | "multi" | "checkbox" | "url" | "page";
export const PROP_TYPES: PropType[] = ["text", "number", "date", "select", "multi", "checkbox", "url", "page"];
export interface PropValue { type: PropType; value: unknown }
export interface PropDef { key: string; name: string; type: PropType; options?: string[] }

export function propStrings(v: PropValue): string[] {
  if (Array.isArray(v.value)) return v.value.filter((x): x is string => typeof x === "string");
  if (typeof v.value === "string") return v.value ? [v.value] : [];
  return [];
}

export function formatNumber(n: number): string {
  return Number.isInteger(n) && Math.abs(n) < 1e15 ? String(n) : String(n);
}

/** `PropValue.display`: plain text, as in lists and front matter. */
export function propDisplay(v: PropValue): string {
  if (v.type === "page") return propStrings(v).map((s) => PAGE_REF.exec(s)?.[1]).filter((s) => s !== undefined).join(", ");
  const x = v.value;
  if (x === null || x === undefined) return "";
  if (typeof x === "string") return x;
  if (typeof x === "boolean") return x ? "Yes" : "No";
  if (typeof x === "number") return formatNumber(x);
  if (Array.isArray(x)) return propStrings(v).join(", ");
  return "";
}

export function propNumber(v: PropValue): number | null {
  if (typeof v.value === "number") return v.value;
  if (typeof v.value === "string") {
    const n = Number(v.value.replace(/,/g, "").trim());
    return v.value.trim() !== "" && Number.isFinite(n) ? n : null;
  }
  return null;
}

export function propIsEmpty(v: PropValue): boolean {
  const x = v.value;
  if (x === null || x === undefined) return true;
  if (typeof x === "string") return x === "";
  if (Array.isArray(x)) return x.length === 0;
  if (typeof x === "boolean") return !x;
  return false;
}

export function isISODate(s: string): boolean {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
  if (!m) return false;
  const mo = Number(m[2]), d = Number(m[3]);
  return mo >= 1 && mo <= 12 && d >= 1 && d <= 31;
}

/** `PropValue.coerced(to:)`: a value read as `type` (a column's type wins over the stored one). */
export function coerce(v: PropValue, type: PropType): PropValue {
  if (type === v.type) return v;
  switch (type) {
    case "number": { const n = propNumber(v); return { type, value: n }; }
    case "checkbox": {
      if (typeof v.value === "boolean") return { type, value: v.value };
      if (typeof v.value === "string") return { type, value: ["true", "yes", "1", "x", "✓"].includes(v.value.toLowerCase()) };
      if (typeof v.value === "number") return { type, value: v.value !== 0 };
      return { type, value: false };
    }
    case "multi": {
      if (v.type === "page") return { type, value: propStrings(v).map((s) => PAGE_REF.exec(s)?.[1]).filter((s) => s !== undefined) };
      const strings = propStrings(v);
      return { type, value: strings.length ? strings : propDisplay(v).split(",").map((s) => s.trim()).filter((s) => s) };
    }
    case "page": {
      const refs = propStrings(v).flatMap((s) => [...s.matchAll(/\[\[([^\]|\n]*)\|p:([A-Za-z0-9_:.-]+)\]\]/g)].map((m) => m[0]));
      return { type, value: refs.length ? refs : null };
    }
    default: {
      const strings = propStrings(v);
      if (type === "select" && strings.length > 1) return { type, value: strings[0] };
      return { type, value: propDisplay(v) };
    }
  }
}

// MARK: - Front matter (FrontMatter, M6-7)

export type FMValue =
  | { k: "text"; s: string } | { k: "quoted"; s: string } | { k: "bool"; b: boolean } | { k: "number"; n: number }
  | { k: "date"; s: string } | { k: "dateTime"; s: string } | { k: "list"; items: string[] } | { k: "null" };

export interface FMField { key: string; value: FMValue }

const trimWS = (s: string) => s.replace(/^[ \t]+|[ \t]+$/g, "");

/** `FrontMatter.parse`: the fields in order, and the text after the block (all of it when there's none). */
export function parseFrontMatter(input: string): { fields: FMField[]; body: string } {
  const text = input.startsWith("﻿") ? input.slice(1) : input;
  const lines = text.split("\n").map((l) => (l.endsWith("\r") ? l.slice(0, -1) : l));
  if (lines.length === 0 || trimWS(lines[0]) !== "---") return { fields: [], body: text };
  let end = -1;
  for (let j = 1; j < lines.length; j++) {
    const t = trimWS(lines[j]);
    if (t === "---" || t === "...") { end = j; break; }
  }
  if (end < 0) return { fields: [], body: text };
  const body = lines.slice(end + 1).join("\n");
  const fields: FMField[] = [];
  let i = 1;
  while (i < end) {
    const line = lines[i];
    i++;
    if (trimWS(line) === "" || line.startsWith("#") || line.startsWith(" ") || line.startsWith("\t")) continue;
    const kv = splitKey(line);
    if (!kv) continue;
    const [key, rest] = kv;
    if (rest === "") {
      const items: string[] = [];
      while (i < end) {
        const item = listItem(lines[i]);
        if (item === null) break;
        items.push(item);
        i++;
      }
      fields.push({ key, value: items.length ? { k: "list", items } : { k: "null" } });
    } else if (rest === "|" || rest === ">" || rest.startsWith("|-") || rest.startsWith(">-")) {
      const block: string[] = [];
      while (i < end && (lines[i].startsWith(" ") || lines[i].startsWith("\t") || lines[i] === "")) {
        block.push(trimWS(lines[i]));
        i++;
      }
      fields.push({ key, value: { k: "text", s: block.join(rest.startsWith("|") ? "\n" : " ").trim() } });
    } else {
      fields.push({ key, value: scalarOrList(rest) });
    }
  }
  return { fields, body };
}

function splitKey(line: string): [string, string] | null {
  const q = line[0];
  if (q === '"' || q === "'") {
    const close = line.indexOf(q, 1);
    if (close < 0) return null;
    const key = line.slice(1, close);
    const after = line.slice(close + 1).replace(/^ +/, "");
    if (after[0] !== ":") return null;
    return [unescape(key, q), trimWS(stripComment(after.slice(1)))];
  }
  let at = line.indexOf(": ");
  let len = 2;
  if (at < 0 && line.endsWith(":")) { at = line.length - 1; len = 1; }
  if (at < 0) return null;
  const key = trimWS(line.slice(0, at));
  if (!key) return null;
  return [key, trimWS(stripComment(line.slice(at + len)))];
}

function stripComment(s: string): string {
  const t = trimWS(s);
  const f = t[0];
  if (f === undefined || f === '"' || f === "'" || f === "[") return t;
  const r = t.indexOf(" #");
  return r < 0 ? t : t.slice(0, r);
}

function listItem(line: string): string | null {
  const t = trimWS(line);
  if (!(t === "-" || t.startsWith("- "))) return null;
  return fmString(trimWS(stripComment(t.slice(1))));
}

function scalarOrList(s: string): FMValue {
  if (s.startsWith("[") && s.endsWith("]")) {
    const inner = s.slice(2, -2);
    const oneLink = s.startsWith("[[") && s.endsWith("]]") && !inner.includes("[[") && !inner.includes("]]");
    if (!oneLink) return { k: "list", items: splitList(s.slice(1, -1)).map(fmString).filter((x) => x) };
  }
  return scalar(s);
}

export function scalar(s: string): FMValue {
  const q = s[0];
  if ((q === '"' || q === "'") && s.length >= 2 && s[s.length - 1] === q) return { k: "quoted", s: unescape(s.slice(1, -1), q) };
  switch (s) {
    case "": case "~": case "null": case "Null": case "NULL": return { k: "null" };
    case "true": case "True": case "TRUE": return { k: "bool", b: true };
    case "false": case "False": case "FALSE": return { k: "bool", b: false };
  }
  if (/^[-+]?(\d+(\.\d*)?|\.\d+)([eE][-+]?\d+)?$/.test(s) && Number.isFinite(Number(s))) return { k: "number", n: Number(s) };
  if (isISODate(s)) return { k: "date", s };
  if (s.length > 10 && isISODate(s.slice(0, 10)) && /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}.*$/.test(s)) return { k: "dateTime", s };
  return { k: "text", s };
}

function fmString(s: string): string {
  return fmValueString(scalar(s));
}

export function fmValueString(v: FMValue): string {
  switch (v.k) {
    case "text": case "quoted": case "date": case "dateTime": return v.s;
    case "bool": return v.b ? "true" : "false";
    case "number": return formatNumber(v.n);
    case "list": return v.items.join(", ");
    case "null": return "";
  }
}

function splitList(s: string): string[] {
  const items: string[] = [];
  let current = "";
  let quote: string | null = null;
  let depth = 0;
  for (const c of s) {
    if (quote) {
      current += c;
      if (c === quote) quote = null;
      continue;
    }
    if ((c === '"' || c === "'") && trimWS(current) === "") { quote = c; current += c; }
    else if (c === "[") { depth++; current += c; }
    else if (c === "]") { depth--; current += c; }
    else if (c === "," && depth === 0) { items.push(trimWS(current)); current = ""; }
    else current += c;
  }
  if (trimWS(current)) items.push(trimWS(current));
  return items;
}

function unescape(s: string, quote: string): string {
  if (quote !== '"') return s.replace(/''/g, "'");
  let out = "";
  let escaped = false;
  for (const c of s) {
    if (escaped) {
      out += c === "n" ? "\n" : c === "t" ? "\t" : c;
      escaped = false;
    } else if (c === "\\") escaped = true;
    else out += c;
  }
  return out;
}

export interface PageRef { id: string; title: string }

export interface ImportedPage {
  body: string;
  props: { name: string; value: PropValue }[];
  icon?: string;
  iconColor?: string;
  font?: string;
  width?: string;
  /** A `[[Title]]` value that found no page. */
  unresolved: string[];
}

const EXPORT_KEYS = new Set(["id", "kind", "date", "created", "updated", "icon", "color", "pinned", "font", "width"]);
const ICON_COLORS = new Set(["red", "orange", "yellow", "green", "mint", "teal", "cyan", "blue", "indigo", "purple", "pink", "brown", "gray"]);

/** `FrontMatter.page(from:)`: a page made from a markdown file's text. */
export function pageFromMarkdown(text: string, fallbackTitle: string | null, types: Map<string, PropType>,
  resolve: (title: string) => PageRef | null): ImportedPage {
  const { fields, body: rawBody } = parseFrontMatter(text.normalize("NFC"));
  let body = rawBody.replace(/^\n+/, "");
  const ours = fields.some((f) => f.key === "id");
  const result: ImportedPage = { body: "", props: [], unresolved: [] };
  let title: string | null = null;
  const typeFor = (key: string) => types.get(key) ?? [...types].find(([k]) => k.toLowerCase() === key.toLowerCase())?.[1];
  for (const f of fields) {
    const lower = f.key.toLowerCase();
    if (ours && EXPORT_KEYS.has(f.key)) {
      const s = fmValueString(f.value);
      if (f.key === "icon") result.icon = s || undefined;
      if (f.key === "color") result.iconColor = ICON_COLORS.has(s) ? s : undefined;
      if (f.key === "font") result.font = s || undefined;
      if (f.key === "width") result.width = s || undefined;
      continue;
    }
    if (lower === "title") { title = fmValueString(f.value); continue; }
    if (f.value.k === "null") continue;
    if (lower === "aliases" || lower === "alias" || lower === "tags" || lower === "tag") {
      const items = fmList(f.value).map((x) => (lower.startsWith("tag") && x.startsWith("#") ? x.slice(1) : x)).filter((x) => x);
      if (!items.length) continue;
      const name = f.key === lower ? (lower.startsWith("tag") ? "Tags" : "Aliases") : f.key;
      result.props.push({ name, value: { type: "multi", value: items } });
      continue;
    }
    let value = infer(f.value, resolve, result.unresolved);
    const type = typeFor(f.key);
    if (type && type !== value.type) {
      const c = coerce(value, type);
      if (!propIsEmpty(c) || c.type === "checkbox") value = c;
    }
    result.props.push({ name: f.key, value });
  }
  const first = splitTitle(body).first;
  const hasTitleLine = /^#{1,6}[ \t]+\S.*$/.test(first);
  const t = [title, fallbackTitle].map((x) => x?.trim()).find((x) => x);
  if (!hasTitleLine && t) body = "# " + t.replace(/\n/g, " ") + "\n" + (body ? "\n" + body : "");
  result.body = body;
  return result;
}

function fmList(v: FMValue): string[] {
  if (v.k === "list") return v.items;
  if (v.k === "null") return [];
  return fmValueString(v).split(",").map((s) => s.trim());
}

/** `FrontMatter.infer`: a value's type. */
function infer(v: FMValue, resolve: (t: string) => PageRef | null, unresolved: string[]): PropValue {
  const link = (s: string): string | null => {
    if (PAGE_REF.test(s)) return s;
    if (!(s.startsWith("[[") && s.endsWith("]]"))) return null;
    const inner = s.slice(2, -2);
    const t = inner.split("|")[0].trim();
    const ref = resolve(t);
    if (!ref) { unresolved.push(t); return null; }
    return linkMarkdown(ref.id, ref.title);
  };
  switch (v.k) {
    case "bool": return { type: "checkbox", value: v.b };
    case "number": return { type: "number", value: v.n };
    case "date": return { type: "date", value: v.s };
    case "dateTime": return { type: "date", value: v.s.slice(0, 10) };
    case "list": {
      const refs = v.items.map(link);
      if (v.items.length && refs.every((r) => r !== null)) return { type: "page", value: refs };
      return { type: "multi", value: v.items };
    }
    case "null": return { type: "text", value: "" };
    case "text": case "quoted": {
      const s = v.s;
      if ((s.startsWith("https://") || s.startsWith("http://")) && !s.includes(" ")) return { type: "url", value: s };
      const ref = link(s);
      if (ref) return { type: "page", value: [ref] };
      return { type: "text", value: s };
    }
  }
}

/** `quotedString` (MarkdownExporter). */
export function quoted(s: string): string {
  return '"' + s.replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"';
}

export function yamlKey(s: string): string {
  const plain = s !== "" && /^[\p{L}\p{N}_\- ]+$/u.test(s) && !s.startsWith(" ") && !s.startsWith("-");
  return plain ? s : quoted(s);
}

/** `MarkdownExporter.yamlValue`. */
export function yamlValue(v: PropValue): string {
  switch (v.type) {
    case "page": return "[" + propStrings(v).map((s) => PAGE_REF.exec(s)).filter((m) => m).map((m) => quoted(`[[${m![1]}]]`)).join(", ") + "]";
    case "number": { const n = propNumber(v); return n === null ? "null" : formatNumber(n); }
    case "checkbox": return v.value === true ? "true" : "false";
    case "date": return typeof v.value === "string" && isISODate(v.value) ? v.value : quoted(propDisplay(v));
    case "multi": return "[" + propStrings(v).map(quoted).join(", ") + "]";
    default: return quoted(propDisplay(v));
  }
}

// MARK: - Sort keys (FractionalIndex)

const DIGITS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";

function digitValue(c: string): number {
  const v = DIGITS.indexOf(c);
  if (v < 0) throw new Error("sort key: not a key digit");
  return v;
}

/** `FractionalIndex.between`: a key strictly between `a` and `b` (null = open end). Appends grow with the log of the list. */
export function between(a: string | null, b: string | null): string {
  return b === null ? after(a ?? "") : midpoint(a ?? "", b);
}

/** `FractionalIndex.after`: `a`'s leading z's, then its next digits (1 to 4 as the z's grow) plus one. */
function after(a: string): string {
  let h = 0;
  while (h < a.length && a[h] === "z") h++;
  const width = Math.min(h + 1, 4);
  if (h === a.length) return h === 0 ? "V" : a + "0".repeat(width - 1) + "1";
  const t = a.slice(h, h + width).padEnd(width, "0").split("");
  for (let i = t.length - 1; ; i--) {
    const v = digitValue(t[i]) + 1;
    if (v < DIGITS.length) { t[i] = DIGITS[v]; break; }
    t[i] = "0";
  }
  while (t[t.length - 1] === "0") t.pop();
  return a.slice(0, h) + t.join("");
}

/** `FractionalIndex.midpoint`, one digit at a time. */
function midpoint(a: string, bIn: string): string {
  let out = "";
  let b: string | null = bIn;
  while (true) {
    if (b !== null) {
      let n = 0;
      while (n < b.length && (n < a.length ? a[n] : "0") === b[n]) n++;
      if (n > 0) { out += b.slice(0, n); a = a.slice(Math.min(n, a.length)); b = b.slice(n); continue; }
    }
    const da = a === "" ? 0 : digitValue(a[0]);
    const db = b === null || b === "" ? DIGITS.length : digitValue(b[0]);
    if (db - da > 1) return out + DIGITS[Math.floor((da + db) / 2)];
    if (b !== null && b.length > 1) return out + b[0];
    out += DIGITS[da];
    a = a.slice(1);
    b = null;
  }
}

// MARK: - Ids (PageID)

const hex = (b: Uint8Array) => [...b].map((x) => x.toString(16).padStart(2, "0")).join("");
const uuidFormat = (h: string) => `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20, 32)}`;

/** `PageID.make`: a time-ordered UUIDv7, lowercase. */
export function uuid7(now = Date.now()): string {
  const b = crypto.getRandomValues(new Uint8Array(16));
  for (let i = 0; i < 6; i++) b[i] = Math.floor(now / 2 ** (8 * (5 - i))) & 0xff;
  b[6] = (b[6] & 0x0f) | 0x70;
  b[8] = (b[8] & 0x3f) | 0x80;
  return uuidFormat(hex(b));
}

const DAILY_NS = new Uint8Array([0x6b, 0x69, 0x74, 0x2e, 0x62, 0x69, 0x74, 0x2d, 0x9d, 0x61, 0x69, 0x6c, 0x79, 0x2d, 0x6e, 0x73]);

async function uuid5(name: string): Promise<string> {
  const data = new Uint8Array([...DAILY_NS, ...new TextEncoder().encode(name)]);
  const b = new Uint8Array((await crypto.subtle.digest("SHA-1", data)).slice(0, 16));
  b[6] = (b[6] & 0x0f) | 0x50;
  b[8] = (b[8] & 0x3f) | 0x80;
  return uuidFormat(hex(b));
}

/** `PageID.daily`: the same id on every device for a day. */
export const dailyId = (iso: string) => uuid5(`daily-${iso}`);
/** SHA-1, synchronous (a write mustn't await between reading a page and committing: another
 *  request could run in between). Only for UUIDv5 names. */
function sha1(data: Uint8Array): Uint8Array {
  const words = new Uint32Array((((data.length + 8) >> 6) + 1) * 16);
  for (let i = 0; i < data.length; i++) words[i >> 2] |= data[i] << (24 - (i % 4) * 8);
  words[data.length >> 2] |= 0x80 << (24 - (data.length % 4) * 8);
  words[words.length - 1] = data.length * 8;
  const h = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0];
  const w = new Uint32Array(80);
  const rotl = (x: number, n: number) => (x << n) | (x >>> (32 - n));
  for (let o = 0; o < words.length; o += 16) {
    for (let t = 0; t < 80; t++) w[t] = t < 16 ? words[o + t] : rotl(w[t - 3] ^ w[t - 8] ^ w[t - 14] ^ w[t - 16], 1);
    let [a, b, c, d, e] = h;
    for (let t = 0; t < 80; t++) {
      const f = t < 20 ? (b & c) | (~b & d) : t < 40 ? b ^ c ^ d : t < 60 ? (b & c) | (b & d) | (c & d) : b ^ c ^ d;
      const k = t < 20 ? 0x5a827999 : t < 40 ? 0x6ed9eba1 : t < 60 ? 0x8f1bbcdc : 0xca62c1d6;
      const tmp = (rotl(a, 5) + f + e + k + w[t]) >>> 0;
      e = d; d = c; c = rotl(b, 30) >>> 0; b = a; a = tmp;
    }
    h[0] = (h[0] + a) >>> 0; h[1] = (h[1] + b) >>> 0; h[2] = (h[2] + c) >>> 0; h[3] = (h[3] + d) >>> 0; h[4] = (h[4] + e) >>> 0;
  }
  const out = new Uint8Array(20);
  h.forEach((v, i) => { out[i * 4] = v >>> 24; out[i * 4 + 1] = (v >>> 16) & 0xff; out[i * 4 + 2] = (v >>> 8) & 0xff; out[i * 4 + 3] = v & 0xff; });
  return out;
}

/** `PageID.agentRevision`: the body kept before an agent's edit is named by its text, as on devices,
 *  so a device and the server that both keep one version keep one revision. */
export function agentRevisionId(pageId: string, body: string): string {
  const b = sha1(new Uint8Array([...DAILY_NS, ...new TextEncoder().encode(`agent-revision\n${pageId}\n${body}`)])).slice(0, 16);
  b[6] = (b[6] & 0x0f) | 0x50;
  b[8] = (b[8] & 0x3f) | 0x80;
  return uuidFormat(hex(b));
}

/** `PageID.dailyTemplate`. */
export const dailyTemplateId = () => uuid5("daily-template");

// MARK: - Daily notes (DailyNotes)

export const DEFAULT_TEMPLATE = "# Daily template\n\n";

/** "Monday, November 30" (the Worker has no system language: English). */
export function dailyTitle(iso: string): string {
  const [y, m, d] = iso.split("-").map(Number);
  const date = new Date(Date.UTC(y, m - 1, d, 12));
  return date.toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric", timeZone: "UTC" });
}

/** `DailyNotes.body(for:template:)`, normalized. */
export function dailyBody(iso: string, template: string | null): string {
  const rest = splitTitle(template ?? DEFAULT_TEMPLATE).rest;
  return normalizedBody(`# ${dailyTitle(iso)}\n` + (rest === "" ? "\n" : rest.slice(1)));
}

// MARK: - Paragraph merge (ParagraphMerge, M1-8)

/** Lines of `base` removed and lines of `side` inserted, from an LCS line diff. */
function lineChanges(base: string[], side: string[]): { removed: Set<number>; inserted: Set<number> } {
  const n = base.length, m = side.length;
  // Common prefix and suffix first: most edits touch a few lines.
  let pre = 0;
  while (pre < n && pre < m && base[pre] === side[pre]) pre++;
  let suf = 0;
  while (suf < n - pre && suf < m - pre && base[n - 1 - suf] === side[m - 1 - suf]) suf++;
  const a = base.slice(pre, n - suf), b = side.slice(pre, m - suf);
  const removed = new Set<number>(), inserted = new Set<number>();
  const rows = a.length + 1, cols = b.length + 1;
  if (a.length * b.length > 4_000_000) {
    // Too big to diff line by line: the middle is replaced.
    a.forEach((_, i) => removed.add(pre + i));
    b.forEach((_, j) => inserted.add(pre + j));
    return { removed, inserted };
  }
  const lcs = new Uint32Array(rows * cols);
  for (let i = a.length - 1; i >= 0; i--) {
    for (let j = b.length - 1; j >= 0; j--) {
      lcs[i * cols + j] = a[i] === b[j] ? lcs[(i + 1) * cols + j + 1] + 1 : Math.max(lcs[(i + 1) * cols + j], lcs[i * cols + j + 1]);
    }
  }
  let i = 0, j = 0;
  while (i < a.length || j < b.length) {
    if (i < a.length && j < b.length && a[i] === b[j]) { i++; j++; }
    else if (j < b.length && (i === a.length || lcs[i * cols + j + 1] >= lcs[(i + 1) * cols + j])) { inserted.add(pre + j); j++; }
    else { removed.add(pre + i); i++; }
  }
  return { removed, inserted };
}

interface Hunk { lo: number; hi: number; lines: string[]; side: "local" | "remote" }

function hunks(base: string[], side: string[], tag: "local" | "remote"): Hunk[] {
  const { removed, inserted } = lineChanges(base, side);
  const out: Hunk[] = [];
  let i = 0, j = 0;
  while (i < base.length || j < side.length) {
    const unchanged = i < base.length && j < side.length && !removed.has(i) && !inserted.has(j);
    if (unchanged) { i++; j++; continue; }
    const bs = i, ss = j;
    do {
      while (i < base.length && removed.has(i)) i++;
      while (j < side.length && inserted.has(j)) j++;
    } while ((i < base.length && removed.has(i)) || (j < side.length && inserted.has(j)));
    if (bs === i && ss === j) { i++; j++; continue; }
    out.push({ lo: bs, hi: i, lines: side.slice(ss, j), side: tag });
  }
  return out;
}

function applyHunks(hs: Hunk[], base: string[], lo: number, hi: number): string[] {
  const out: string[] = [];
  let p = lo;
  for (const h of [...hs].sort((x, y) => x.lo - y.lo)) {
    out.push(...base.slice(p, h.lo), ...h.lines);
    p = h.hi;
  }
  out.push(...base.slice(p, hi));
  return out;
}

/** `ParagraphMerge.merge`: both sides diffed against `base`; `winner` takes conflicting paragraphs. */
export function merge(base: string, local: string, remote: string, winner: "local" | "remote" = "remote"): { text: string; conflicts: number } {
  if (local === remote) return { text: local, conflicts: 0 };
  if (local === base) return { text: remote, conflicts: 0 };
  if (remote === base) return { text: local, conflicts: 0 };
  const b = base.split("\n"), l = local.split("\n"), r = remote.split("\n");
  const key = (h: Hunk) => [h.lo, h.lo === h.hi ? 0 : 1];
  const all = [...hunks(b, l, "local"), ...hunks(b, r, "remote")].sort((x, y) => {
    const [a1, a2] = key(x), [b1, b2] = key(y);
    return a1 - b1 || a2 - b2;
  });
  const out: string[] = [];
  let pos = 0, conflicts = 0, i = 0;
  while (i < all.length) {
    const group = [all[i]];
    const lo = all[i].lo;
    let hi = all[i].hi;
    let j = i + 1;
    while (j < all.length) {
      const h = all[j];
      const overlaps = h.lo < hi || (h.lo === hi && h.lo === h.hi && lo === hi);
      if (!overlaps) break;
      group.push(h);
      hi = Math.max(hi, h.hi);
      j++;
    }
    out.push(...b.slice(pos, lo));
    const sides = new Set(group.map((h) => h.side));
    if (sides.size === 1) {
      out.push(...applyHunks(group, b, lo, hi));
    } else {
      const mine = applyHunks(group.filter((h) => h.side === "local"), b, lo, hi);
      const theirs = applyHunks(group.filter((h) => h.side === "remote"), b, lo, hi);
      if (mine.join("\n") === theirs.join("\n")) out.push(...mine);
      else if (group.every((h) => h.lo === h.hi)) out.push(...(winner === "local" ? [...theirs, ...mine] : [...mine, ...theirs]));
      else { conflicts++; out.push(...(winner === "local" ? mine : theirs)); }
    }
    pos = hi;
    i = j;
  }
  out.push(...b.slice(pos));
  return { text: out.join("\n"), conflicts };
}
