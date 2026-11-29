/** Op shape and size checks (PLAN §17): the Vault never merges, but it only stores ops that make sense. */

export interface Op {
  opId: string;
  entity: string;
  id: string;
  fields: Record<string, unknown>;
  hlc: string;
  device: string;
}

export const MAX_OPS_PER_PUSH = 500;
export const MAX_OP_BYTES = 2 * 1024 * 1024;

const HLC = /^\d{16}-[0-9a-f]{4,8}-[A-Za-z0-9_-]{1,64}$/;
const ID = /^[A-Za-z0-9_:.-]{1,80}$/;

/** The page fields that sync (`Page.syncFields()` in BitKit), plus the tombstone. */
const PAGE_FIELDS: Record<string, (v: unknown) => boolean> = {
  parentId: (v) => v === null || (typeof v === "string" && ID.test(v)),
  sortKey: (v) => typeof v === "string" && v.length <= 200,
  kind: (v) => v === "note" || v === "daily" || v === "collection" || v === "template",
  body: (v) => typeof v === "string",
  icon: (v) => v === null || (typeof v === "string" && v.length <= 100),
  iconColor: (v) => v === null || (typeof v === "string" && v.length <= 40),
  font: (v) => v === null || (typeof v === "string" && v.length <= 40),
  width: (v) => v === null || (typeof v === "string" && v.length <= 40),
  printTemplate: (v) => v === null || (typeof v === "string" && v.length <= 40),
  pinned: (v) => typeof v === "boolean",
  createdAt: (v) => v === null || (typeof v === "number" && Number.isFinite(v)),
  trashedAt: (v) => v === null || (typeof v === "number" && Number.isFinite(v)),
  dailyDate: (v) => v === null || (typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v)),
  deleted: (v) => v === true,
};

/** What this server accepts beyond the M2 protocol (listed by GET /api/health; clients gate on it). */
export const FEATURES = ["printTemplate", "blobs", "revisions"];

/**
 * A conflict's losing version (M3): its own entity, written once, so every
 * device has it (M2-17 kept it only on the device that merged).
 */
const REVISION_FIELDS: Record<string, (v: unknown) => boolean> = {
  pageId: (v) => typeof v === "string" && ID.test(v),
  body: (v) => typeof v === "string",
  at: (v) => typeof v === "number" && Number.isFinite(v),
  reason: (v) => typeof v === "string" && v.length <= 40,
  device: (v) => typeof v === "string" && v.length <= 64,
};

/**
 * Returns an error string, or null if the op is fine. Unknown fields are
 * removed from the op (a newer client's extra field must not cost the whole
 * op, e.g. a body edit coalesced with it); an op left with no fields is an error.
 */
export function invalid(op: unknown): string | null {
  if (typeof op !== "object" || op === null) return "not an object";
  const o = op as Partial<Op>;
  if (typeof o.opId !== "string" || !ID.test(o.opId)) return "bad opId";
  if (o.entity !== "page" && o.entity !== "revision") return "unknown entity";
  const allowed = o.entity === "page" ? PAGE_FIELDS : REVISION_FIELDS;
  if (typeof o.id !== "string" || !ID.test(o.id)) return "bad id";
  if (typeof o.hlc !== "string" || !HLC.test(o.hlc)) return "bad hlc";
  if (typeof o.device !== "string" || o.device.length > 64) return "bad device";
  if (typeof o.fields !== "object" || o.fields === null || Array.isArray(o.fields)) return "bad fields";
  const fields = o.fields as Record<string, unknown>;
  for (const k of Object.keys(fields)) {
    if (!allowed[k]) delete fields[k];
  }
  const keys = Object.keys(fields);
  if (keys.length === 0) return "no fields";
  for (const k of keys) {
    if (!allowed[k](fields[k])) return `bad value for ${k}`;
  }
  // An HLC more than a day ahead of the server clock is a broken device clock.
  if (Number(o.hlc.slice(0, 16)) > Date.now() + 86_400_000) return "hlc from the future";
  return null;
}
