import { DurableObject } from "cloudflare:workers";
import { verifyAccessJWT } from "./access";
import { PageTable, prepareImport, runTool, TOOLS, ToolError, type AgentContext, type PageRow } from "./agent";
import { mcp } from "./mcp";
import { NOT_FOUND_HTML } from "./notFound";
import { addressKey, authMode, MISCONFIGURED, newCode, normalizeCode, PAIR_CODE_MS, PROTOCOL, REDEEM_FAILURES, REDEEM_REPLAY_MS,
  REDEEM_VAULT_FAILURES, REDEEM_VAULT_WINDOW_MS, REDEEM_WINDOW_MS, REQUEST_ID, serverPage, SETUP_CODE_MS, SETUP_CODE_RENEW_MS,
  type CodeKind } from "./setup";
import { invalid, MAX_OPS_PER_PUSH, SLUG, type Op } from "./validate";

/**
 * bit sync server.
 *
 * The Vault Durable Object is the op log: it assigns a monotonically increasing
 * `seq` to every op it has not seen (dedupe by `opId`), stores it in SQLite,
 * keeps a per-entity latest-state snapshot (per-field LWW by HLC) for new
 * devices, and broadcasts ops to every other connected device. It never
 * merges bodies; clients do.
 *
 * Routes:
 *   GET    /                         setup-code mode: the setup code until claimed, then "This is a bit server"
 *   GET    /api/health               {ok, protocol, auth: "access"|"setup", claimed?}
 *   GET    /api/auth/device?name=&redirect=bit://auth   behind Cloudflare Access; mints a device token
 *   POST   /api/redeem               {code, name, request}: a setup, recovery or pairing code → {device, token, recovery?}
 *                                    (setup.ts)
 *   POST   /api/pair                 Add Device: a pairing code for a new device (10 minutes, once)
 *   POST   /api/recovery             setup-code mode: {recovery}, a new recovery code; the old one stops working
 *   GET    /api/vault                {size}: the vault database's bytes
 *   GET    /api/sync?since=<seq>     WebSocket (Bearer token)
 *   GET    /api/ops?since=<seq>      catch-up (Bearer token)
 *   GET    /api/snapshot             bootstrap: every entity's latest fields + clocks, and the seq it covers
 *   GET    /api/devices              list
 *   DELETE /api/devices/<id>         revoke (closes its sockets; rotates the peer key)
 *   GET    /api/peer-key             {key, vault} for nearby devices (TLS-PSK between them)
 *   PUT    /api/blobs/<sha256>       an attachment (image, PDF): stored in R2 under its SHA-256, which is checked
 *   GET    /api/blobs/<sha256>       download it; HEAD: whether it exists
 *   PUT    /api/share/<slug>         a share page: {pageId, html, blobs: [sha]}; images are copied under the share
 *   DELETE /api/share/<slug>         turns it off: the page and its copied images go
 *   GET    /s/<slug>                 public, no Access, noindex: the page; /s/<slug>/b/<sha>: its images
 *
 * Agent API:
 *   POST   /api/agents               mint an agent token (device token): {name, scope: read|write} → {id, token} (shown once)
 *   GET    /api/agents               list: {agents: [{id, name, scope, createdAt, lastUsed}]}
 *   DELETE /api/agents/<id>          revoke (refused at once)
 *   POST   /api/agent/<tool>         one tool call, JSON in and out (Bearer agent token)
 *   POST   /mcp                      MCP, Streamable HTTP, stateless JSON-RPC (Bearer agent token)
 *
 * WebSocket protocol (JSON):
 *   client → server  {type: "push", ops: Op[]}
 *                    {type: "ack", seq}                    "I have applied everything up to seq" (compaction)
 *   server → client  {type: "ack", acks: {opId, seq?, error?}[]}   to the sender (error = rejected, drop it)
 *                    {type: "ops", ops: SeqOp[], head}     backlog on connect (in pages), then broadcasts
 *                    {type: "reset", floor}                the requested `since` was compacted away: bootstrap
 *   "ping" → "pong"  answered without waking the object
 * Close code 4001 = the device token is not valid (revoked).
 */

export interface Env {
  VAULT: DurableObjectNamespace<Vault>;
  /** Attachments by SHA-256. Ops carry only `blob:<sha>` references. */
  BLOBS: R2Bucket;
  /** https://<team>.cloudflareaccess.com */
  ACCESS_TEAM_DOMAIN?: string;
  /** The Access application's audience tag. */
  ACCESS_AUD?: string;
  // Both unset: setup-code mode (setup.ts), what a self-hosted Worker runs.
  /** "1" only in `.dev.vars` for `wrangler dev`: sign-in without Access. Never set in production. */
  DEV_AUTH?: string;
  /** "1" only in tests under `wrangler dev`: `X-Bit-Now` sets the clock codes are checked against. Never set in production. */
  DEV_CLOCK?: string;
}

interface SeqOp extends Op {
  seq: number;
}

interface Device {
  id: string;
  name: string;
  createdAt: number;
  lastSeen: number;
  ackedSeq: number;
}

type ClientMessage = { type: "push"; ops: unknown[] } | { type: "ack"; seq: number };

const PAGE_SIZE = 1000;
/** The failure counter for every address together (not an address). */
const VAULT_KEY = "*";

type RedeemReply = { status: number; device?: string; token?: string; recovery?: string; error?: string };
/** A device unseen this long no longer holds back compaction (it re-bootstraps from the snapshot). */
const STALE_DEVICE_MS = 90 * 86_400_000;

async function sha256(s: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function randomToken(): string {
  const b = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export interface AgentInfo {
  id: string;
  name: string;
  scope: "read" | "write";
  createdAt: number;
  lastUsed: number | null;
}

export type AgentReply =
  | { status: number; result: unknown; error?: undefined }
  | { status: number; error: { code: string; message: string; [k: string]: unknown }; result?: undefined };

const AGENT_WRITES_PER_MINUTE = 60;
const STATUS: Record<string, number> = { not_found: 404, ambiguous: 409, read_only: 403, invalid: 400, conflict: 409 };

/** An agent's device id in ops: `agent-<name>`, as a slug the HLC format allows. */
export function agentDevice(name: string): string {
  const slug = name.toLowerCase().replace(/[^a-z0-9_-]+/g, "-").replace(/-+/g, "-").replace(/^-+|-+$/g, "").slice(0, 40);
  return "agent-" + (slug || "agent");
}

export class Vault extends DurableObject<Env> {
  private sql: SqlStorage;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    ctx.blockConcurrencyWhile(async () => {
      this.sql.exec(`
        CREATE TABLE IF NOT EXISTS ops (
          seq     INTEGER PRIMARY KEY AUTOINCREMENT,
          op_id   TEXT NOT NULL UNIQUE,
          entity  TEXT NOT NULL,
          id      TEXT NOT NULL,
          fields  TEXT NOT NULL,
          hlc     TEXT NOT NULL,
          device  TEXT NOT NULL,
          at      INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS entities (
          entity  TEXT NOT NULL,
          id      TEXT NOT NULL,
          fields  TEXT NOT NULL,
          clocks  TEXT NOT NULL,
          deleted INTEGER NOT NULL DEFAULT 0,
          seq     INTEGER NOT NULL,
          PRIMARY KEY (entity, id)
        );
        CREATE TABLE IF NOT EXISTS devices (
          id          TEXT PRIMARY KEY,
          name        TEXT NOT NULL,
          token_hash  TEXT NOT NULL UNIQUE,
          email       TEXT NOT NULL,
          created_at  INTEGER NOT NULL,
          last_seen   INTEGER NOT NULL,
          revoked_at  INTEGER,
          acked_seq   INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS agents (
          id            TEXT PRIMARY KEY,
          name          TEXT NOT NULL,
          scope         TEXT NOT NULL,
          token_hash    TEXT NOT NULL UNIQUE,
          created_by    TEXT NOT NULL,
          created_at    INTEGER NOT NULL,
          last_used     INTEGER,
          revoked_at    INTEGER,
          window_start  INTEGER NOT NULL DEFAULT 0,
          window_writes INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS agent_bases (
          agent TEXT NOT NULL,
          page  TEXT NOT NULL,
          hlc   TEXT NOT NULL,
          PRIMARY KEY (agent, page)
        );
        CREATE TABLE IF NOT EXISTS shares (
          slug        TEXT PRIMARY KEY,
          page_id     TEXT NOT NULL,
          updated_at  INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS codes (
          code_hash   TEXT PRIMARY KEY,
          kind        TEXT NOT NULL,
          created_by  TEXT,
          created_at  INTEGER NOT NULL,
          expires_at  INTEGER
        );
        CREATE TABLE IF NOT EXISTS redeem_failures (
          ip            TEXT PRIMARY KEY,
          window_start  INTEGER NOT NULL,
          count         INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS redeem_replies (
          key         TEXT PRIMARY KEY,
          reply       TEXT NOT NULL,
          expires_at  INTEGER NOT NULL
        );
      `);
    });
    // Keep-alives never wake a hibernating object.
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }

  // MARK: - Devices (RPC from the Worker)

  async mintDevice(name: string, email: string): Promise<{ id: string; token: string }> {
    const token = randomToken();
    const id = this.insertDevice(name, email, token, await sha256(token), Date.now());
    return { id, token };
  }

  /** Synchronous, so a caller can mint inside a check-then-write with no await between. */
  private insertDevice(name: string, email: string, token: string, tokenHash: string, now: number): string {
    const id = crypto.randomUUID().toLowerCase();
    this.sql.exec(
      "INSERT INTO devices (id, name, token_hash, email, created_at, last_seen, acked_seq) VALUES (?, ?, ?, ?, ?, ?, 0)",
      id, name.slice(0, 80) || "Device", tokenHash, email, now, now,
    );
    return id;
  }

  /** The device id for a token, or null if unknown or revoked. */
  async authenticate(token: string): Promise<string | null> {
    if (!token || token.length > 200) return null;
    const rows = this.sql
      .exec<{ id: string; last_seen: number }>("SELECT id, last_seen FROM devices WHERE token_hash = ? AND revoked_at IS NULL",
        await sha256(token))
      .toArray();
    if (rows.length === 0) return null;
    const now = Date.now();
    if (now - rows[0].last_seen > 60_000) this.sql.exec("UPDATE devices SET last_seen = ? WHERE id = ?", now, rows[0].id);
    return rows[0].id;
  }

  private isLiveDevice(id: string): boolean {
    return this.sql.exec("SELECT 1 FROM devices WHERE id = ? AND revoked_at IS NULL", id).toArray().length > 0;
  }

  listDevices(): Device[] {
    return this.sql
      .exec<{ id: string; name: string; created_at: number; last_seen: number; acked_seq: number }>(
        "SELECT id, name, created_at, last_seen, acked_seq FROM devices WHERE revoked_at IS NULL ORDER BY created_at")
      .toArray()
      .map((r) => ({ id: r.id, name: r.name, createdAt: r.created_at, lastSeen: r.last_seen, ackedSeq: r.acked_seq }));
  }

  // MARK: - Codes (setup.ts; RPC from the Worker)
  // Each method hashes first and then reads and writes with no await in between: a Durable Object
  // runs one event at a time only until it awaits, so a check and its write must not straddle one.

  private metaValue(key: string): string | undefined {
    return this.sql.exec<{ value: string }>("SELECT value FROM meta WHERE key = ?", key).toArray()[0]?.value;
  }

  private setMetaValue(key: string, value: string) {
    this.sql.exec("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", key, value);
  }

  /**
   * The vault has an owner: someone redeemed a setup code, or any device or
   * op exists (a vault signed in to through Access never had a setup code).
   */
  isClaimed(): boolean {
    if (this.metaValue("claimedAt") !== undefined) return true;
    return this.sql.exec(`SELECT EXISTS (SELECT 1 FROM devices) OR EXISTS (SELECT 1 FROM ops)
      OR EXISTS (SELECT 1 FROM entities) AS claimed`).one().claimed === 1;
  }

  /**
   * The root page's setup code; null once the server is claimed. Repeat
   * visits get the same code for its hour (a reload or a crawler doesn't
   * evict the owner's); with `SETUP_CODE_RENEW_MS` left, the next visit gets
   * a new one and the old one stays valid until it expires. Its plain text
   * is kept in `meta` only until the claim.
   */
  async setupCode(now = Date.now()): Promise<string | null> {
    const candidate = newCode(3);
    const candidateHash = await sha256(normalizeCode(candidate));
    if (this.isClaimed()) {
      this.sql.exec("DELETE FROM meta WHERE key IN ('setupCode', 'setupCodeAt')");
      return null;
    }
    this.sql.exec("DELETE FROM codes WHERE kind = 'setup' AND expires_at < ?", now);
    const current = this.metaValue("setupCode");
    const at = Number(this.metaValue("setupCodeAt") ?? "0");
    if (current && now >= at && now < at + SETUP_CODE_MS - SETUP_CODE_RENEW_MS) return current;
    this.sql.exec("INSERT INTO codes (code_hash, kind, created_at, expires_at) VALUES (?, 'setup', ?, ?)",
      candidateHash, now, now + SETUP_CODE_MS);
    this.setMetaValue("setupCode", candidate);
    this.setMetaValue("setupCodeAt", String(now));
    return candidate;
  }

  /** Add Device: a short-lived, single-use pairing code from a signed-in device. */
  async pairCode(createdBy: string, now = Date.now()): Promise<{ code: string; expiresAt: number }> {
    const code = newCode(4);
    const hash = await sha256(normalizeCode(code));
    this.sql.exec("DELETE FROM codes WHERE kind = 'pair' AND expires_at < ?", now);
    this.sql.exec("INSERT INTO codes (code_hash, kind, created_by, created_at, expires_at) VALUES (?, 'pair', ?, ?, ?)",
      hash, createdBy, now, now + PAIR_CODE_MS);
    return { code, expiresAt: now + PAIR_CODE_MS };
  }

  /** One recovery code per vault: `code` replaces any other. Synchronous (see above). */
  private replaceRecovery(hash: string, createdBy: string, now: number) {
    this.sql.exec("DELETE FROM codes WHERE kind = 'recovery'");
    this.sql.exec("INSERT INTO codes (code_hash, kind, created_by, created_at) VALUES (?, 'recovery', ?, ?)", hash, createdBy, now);
  }

  /** `POST /api/recovery`: a new recovery code (setup-code mode); the old one stops working. */
  async newRecovery(createdBy: string, now = Date.now()): Promise<string> {
    const recovery = newCode(6);
    this.replaceRecovery(await sha256(normalizeCode(recovery)), createdBy, now);
    return recovery;
  }

  /** Counts one wrong code against `key` and against the whole vault. */
  private countFailure(key: string, now: number) {
    const bump = (k: string, window: number) => {
      const row = this.sql.exec<{ window_start: number }>("SELECT window_start FROM redeem_failures WHERE ip = ?", k).toArray()[0];
      if (!row || now - row.window_start >= window) {
        this.sql.exec(`INSERT INTO redeem_failures (ip, window_start, count) VALUES (?, ?, 1)
          ON CONFLICT(ip) DO UPDATE SET window_start = excluded.window_start, count = 1`, k, now);
      } else {
        this.sql.exec("UPDATE redeem_failures SET count = count + 1 WHERE ip = ?", k);
      }
    };
    bump(key, REDEEM_WINDOW_MS);
    bump(VAULT_KEY, REDEEM_VAULT_WINDOW_MS);
    this.sql.exec("DELETE FROM redeem_failures WHERE ip != ? AND window_start < ?", VAULT_KEY, now - REDEEM_WINDOW_MS);
  }

  private limited(key: string, limit: number, window: number, now: number): boolean {
    const row = this.sql.exec<{ window_start: number; count: number }>(
      "SELECT window_start, count FROM redeem_failures WHERE ip = ?", key).toArray()[0];
    return !!row && now - row.window_start < window && row.count >= limit;
  }

  /**
   * Redeems a setup, recovery or pairing code for a new device token. A
   * setup or recovery code also returns the vault's next recovery code
   * (shown once). `setupMode` false (Access): only pairing codes count.
   * `request` (a client nonce): the same code and nonce within
   * `REDEEM_REPLAY_MS` get the same reply again (setup.ts).
   */
  async redeem(code: string, name: string, address: string, setupMode: boolean, request: string, now = Date.now()):
    Promise<RedeemReply> {
    // Every await first; from here on the check and the writes run as one event.
    const hash = await sha256(normalizeCode(code));
    const token = randomToken();
    const tokenHash = await sha256(token);
    const recovery = newCode(6);
    const recoveryHash = await sha256(normalizeCode(recovery));
    const replayKey = `${hash}:${request}`;

    this.sql.exec("DELETE FROM redeem_replies WHERE expires_at < ?", now);
    const kept = this.sql.exec<{ reply: string }>("SELECT reply FROM redeem_replies WHERE key = ?", replayKey).toArray()[0];
    if (kept) return JSON.parse(kept.reply) as RedeemReply;
    if (this.limited(address, REDEEM_FAILURES, REDEEM_WINDOW_MS, now)
      || this.limited(VAULT_KEY, REDEEM_VAULT_FAILURES, REDEEM_VAULT_WINDOW_MS, now)) {
      return { status: 429, error: "Too many wrong codes. Try again in a few minutes." };
    }
    const row = this.sql.exec<{ kind: CodeKind; expires_at: number | null }>(
      "SELECT kind, expires_at FROM codes WHERE code_hash = ?", hash).toArray()[0];
    const valid = row && (row.expires_at === null || row.expires_at >= now) && (setupMode || row.kind === "pair")
      && !(row.kind === "setup" && this.isClaimed());
    if (!valid) {
      this.countFailure(address, now);
      return { status: 403, error: "That code isn’t valid. It may have expired or been used already." };
    }
    this.sql.exec("DELETE FROM codes WHERE code_hash = ?", hash);
    if (row.kind === "setup") {
      this.setMetaValue("claimedAt", String(now));
      this.sql.exec("DELETE FROM codes WHERE kind = 'setup'");
      this.sql.exec("DELETE FROM meta WHERE key IN ('setupCode', 'setupCodeAt')");
    }
    const device = this.insertDevice(name, row.kind, token, tokenHash, now);
    let reply: RedeemReply = { status: 200, device, token };
    if (row.kind !== "pair") {
      this.replaceRecovery(recoveryHash, device, now);
      reply = { ...reply, recovery };
    }
    this.sql.exec("INSERT INTO redeem_replies (key, reply, expires_at) VALUES (?, ?, ?)", replayKey, JSON.stringify(reply), now + REDEEM_REPLAY_MS);
    await this.wakeBy(Date.now() + REDEEM_REPLAY_MS);
    return reply;
  }

  /** The alarm runs by `at` at the latest (it deletes kept redeem replies, a token among them). */
  private async wakeBy(at: number) {
    const alarm = await this.ctx.storage.getAlarm();
    if (alarm === null || alarm > at) await this.ctx.storage.setAlarm(at);
  }

  /** The vault's SQLite database, in bytes (the free plan allows 1 GB per object). */
  vaultSize(): number {
    return this.ctx.storage.sql.databaseSize;
  }

  revokeDevice(id: string): boolean {
    // Its unused pairing codes go with it, and the agent tokens it made.
    this.sql.exec("DELETE FROM codes WHERE kind = 'pair' AND created_by = ?", id);
    const now = Date.now();
    this.sql.exec("DELETE FROM agent_bases WHERE agent IN (SELECT id FROM agents WHERE created_by = ? AND revoked_at IS NULL)", id);
    this.sql.exec("UPDATE agents SET revoked_at = ? WHERE created_by = ? AND revoked_at IS NULL", now, id);
    const changed = this.sql.exec("UPDATE devices SET revoked_at = ? WHERE id = ? AND revoked_at IS NULL", now, id).rowsWritten;
    // A revoked device must not keep talking to the others nearby: a new key; devices fetch it on their next connect.
    if (changed > 0) this.sql.exec("DELETE FROM meta WHERE key = 'peerKey'");
    for (const ws of this.ctx.getWebSockets(id)) {
      try { ws.close(4001, "revoked"); } catch { /* already closing */ }
    }
    return changed > 0;
  }

  // MARK: - Nearby (RPC from the Worker)

  /**
   * The vault's peer key: 32 random bytes that nearby devices use as the TLS
   * pre-shared key between them, so only this vault's signed-in devices can
   * connect or read. Minted on first use and again after a device is revoked.
   * `vault` is a random id that never changes: devices advertise only a hash
   * of it, to skip other vaults' devices without connecting.
   */
  peerKey(): { key: string; vault: string } {
    const get = (k: string) => this.sql.exec<{ value: string }>("SELECT value FROM meta WHERE key = ?", k).toArray()[0]?.value;
    const set = (k: string, v: string) =>
      this.sql.exec("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", k, v);
    let vault = get("vaultId");
    if (!vault) { vault = crypto.randomUUID().toLowerCase(); set("vaultId", vault); }
    let key = get("peerKey");
    if (!key) {
      key = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32))));
      set("peerKey", key);
    }
    return { key, vault };
  }

  // MARK: - Agent tokens (RPC from the Worker)

  /**
   * An agent token: minted by a signed-in device, shown once, stored hashed.
   * Agents aren't devices: they never hold back compaction and can't use
   * the sync routes; a device token can't call the agent API.
   */
  async mintAgent(name: string, scope: string, createdBy: string): Promise<{ id: string; token: string; name: string; scope: string }> {
    const clean = name.normalize("NFC").replace(/[\u0000-\u001f]/g, " ").trim().slice(0, 40) || "Agent";
    const token = "bit_agent_" + randomToken();
    const id = crypto.randomUUID().toLowerCase();
    this.sql.exec(
      "INSERT INTO agents (id, name, scope, token_hash, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?)",
      id, clean, scope === "write" ? "write" : "read", await sha256(token), createdBy, Date.now(),
    );
    return { id, token, name: clean, scope: scope === "write" ? "write" : "read" };
  }

  listAgents(): AgentInfo[] {
    return this.sql
      .exec<{ id: string; name: string; scope: string; created_at: number; last_used: number | null }>(
        "SELECT id, name, scope, created_at, last_used FROM agents WHERE revoked_at IS NULL ORDER BY created_at")
      .toArray()
      .map((r) => ({ id: r.id, name: r.name, scope: r.scope === "write" ? "write" : "read", createdAt: r.created_at, lastUsed: r.last_used }));
  }

  revokeAgent(id: string): boolean {
    this.sql.exec("DELETE FROM agent_bases WHERE agent = ?", id);
    return this.sql.exec("UPDATE agents SET revoked_at = ? WHERE id = ? AND revoked_at IS NULL", Date.now(), id).rowsWritten > 0;
  }

  /** The agent a token belongs to, or null (unknown, revoked). */
  async authenticateAgent(token: string): Promise<{ id: string; name: string; scope: string } | null> {
    if (!token.startsWith("bit_agent_") || token.length > 200) return null;
    const rows = this.sql
      .exec<{ id: string; name: string; scope: string; last_used: number | null }>(
        "SELECT id, name, scope, last_used FROM agents WHERE token_hash = ? AND revoked_at IS NULL", await sha256(token))
      .toArray();
    if (!rows.length) return null;
    const now = Date.now();
    if (!rows[0].last_used || now - rows[0].last_used > 60_000) this.sql.exec("UPDATE agents SET last_used = ? WHERE id = ?", now, rows[0].id);
    return { id: rows[0].id, name: rows[0].name, scope: rows[0].scope };
  }

  /**
   * One tool call. Auth, the rate limit, the reads and the writes all
   * happen here, in the object's single thread, so a call sees one snapshot
   * and its ops are sequenced together. Returns `{result}` or `{error}`.
   */
  async agentCall(token: string, tool: string, args: Record<string, unknown>, today: string): Promise<AgentReply> {
    const agent = await this.authenticateAgent(token);
    if (!agent) return { status: 401, error: { code: "unauthorized", message: "This agent token isn't valid (revoked?)" } };
    const writes = (TOOLS.find((t) => t.name === tool)?.writes ?? false) && !(tool === "import" && args.dryRun === true);
    if (writes && agent.scope === "write" && !this.allowWrite(agent.id)) {
      return { status: 429, error: { code: "rate_limited", message: `At most ${AGENT_WRITES_PER_MINUTE} writes a minute per token: try again shortly` } };
    }
    const device = agentDevice(agent.name);
    // The snapshot is read as the tool needs it, not parsed whole for every call (perf audit).
    const live = "SELECT id, fields, clocks FROM entities WHERE entity = 'page' AND deleted = 0";
    const pages = new PageTable({
      one: (id) => this.sql.exec<PageRow>(`${live} AND id = ?`, id).toArray()[0] ?? null,
      all: () => this.sql.exec<PageRow>(live),
      children: (parentId) => this.sql.exec<PageRow>(`${live} AND json_extract(fields, '$.parentId') IS ?`, parentId),
    });
    const ctx: AgentContext = {
      name: agent.name, device, canWrite: agent.scope === "write", pages, today,
      hlc: (after) => this.agentClock(device, after),
      write: (ops) => {
        const { acks, fresh } = this.append(ops, device);
        const bad = acks.find((a) => a.error);
        if (bad) throw new ToolError("invalid", `The server refused an op: ${bad.error}`);
        this.broadcast(fresh, null);
      },
      bodyAt: (pageId, ms) => {
        const rows = this.sql.exec<{ fields: string }>(
          `SELECT fields FROM ops WHERE entity = 'page' AND id = ? AND json_extract(fields, '$.body') IS NOT NULL
             AND hlc < ? ORDER BY hlc DESC LIMIT 1`, pageId, String(Math.floor(ms) + 1).padStart(16, "0")).toArray();
        if (!rows.length) return null;
        const body = (JSON.parse(rows[0].fields) as { body?: unknown }).body;
        return typeof body === "string" ? body : null;
      },
      bodyVersionsAt: (pageId, ms) => this.sql.exec<{ n: number }>(
        `SELECT count(*) AS n FROM ops WHERE entity = 'page' AND id = ? AND json_extract(fields, '$.body') IS NOT NULL
           AND substr(hlc, 1, 16) = ?`, pageId, String(Math.floor(ms)).padStart(16, "0")).one().n,
      bodyOf: (pageId, hlc) => {
        const rows = this.sql.exec<{ fields: string }>(
          "SELECT fields FROM ops WHERE entity = 'page' AND id = ? AND hlc = ? AND json_extract(fields, '$.body') IS NOT NULL", pageId, hlc).toArray();
        const body = rows.length ? (JSON.parse(rows[0].fields) as { body?: unknown }).body : null;
        return typeof body === "string" ? body : null;
      },
      // One row per agent and page (the latest version it was handed), gone when the token is revoked.
      handedOut: (pageId, hlc) => {
        this.sql.exec(
          "INSERT INTO agent_bases (agent, page, hlc) VALUES (?, ?, ?) ON CONFLICT(agent, page) DO UPDATE SET hlc = excluded.hlc",
          agent.id, pageId, hlc);
      },
      lastHanded: (pageId) =>
        this.sql.exec<{ hlc: string }>("SELECT hlc FROM agent_bases WHERE agent = ? AND page = ?", agent.id, pageId).toArray()[0]?.hlc ?? null,
      newestRevision: (pageId) =>
        this.sql.exec<{ at: number; reason: string; device: string }>(
          `SELECT json_extract(fields, '$.at') AS at, json_extract(fields, '$.reason') AS reason, json_extract(fields, '$.device') AS device
             FROM entities WHERE entity = 'revision' AND deleted = 0 AND json_extract(fields, '$.pageId') = ?
             ORDER BY json_extract(fields, '$.at') DESC LIMIT 1`, pageId).toArray()[0] ?? null,
    };
    try {
      return { status: 200, result: await runTool(ctx, tool, args) };
    } catch (e) {
      if (e instanceof ToolError) {
        return { status: STATUS[e.code], error: { code: e.code, message: e.message, ...(e.data && typeof e.data === "object" ? e.data : {}) } };
      }
      throw e;
    }
  }

  /** 60 writes a minute per token (a fixed one-minute window). */
  private allowWrite(id: string): boolean {
    const now = Date.now();
    const row = this.sql.exec<{ window_start: number; window_writes: number }>("SELECT window_start, window_writes FROM agents WHERE id = ?", id).one();
    if (now - row.window_start >= 60_000) {
      this.sql.exec("UPDATE agents SET window_start = ?, window_writes = 1 WHERE id = ?", now, id);
      return true;
    }
    if (row.window_writes >= AGENT_WRITES_PER_MINUTE) return false;
    this.sql.exec("UPDATE agents SET window_writes = window_writes + 1 WHERE id = ?", id);
    return true;
  }

  /**
   * An HLC for an agent's write: the Worker's clock, after every clock of
   * the fields it is about to replace (a device clock running ahead must not
   * make the agent's edit lose).
   */
  private agentClock(device: string, after: Record<string, string>[]): string {
    const last = this.sql.exec<{ value: string }>("SELECT value FROM meta WHERE key = 'agentClock'").toArray()[0]?.value ?? "0:0";
    const [lw, lc] = last.split(":").map(Number);
    let max = "";
    for (const clocks of after) for (const c of Object.values(clocks)) if (c > max) max = c;
    const mw = max ? Number(max.slice(0, 16)) : 0;
    const mc = max ? parseInt(max.slice(17, max.indexOf("-", 17)), 16) || 0 : 0;
    // The wall follows the page's own clocks (not the last agent write elsewhere: a device running
    // ahead keeps only its own pages ahead), a millisecond past them, so each version of a page has
    // its own `updated`. The counter keeps equal walls on different pages apart.
    const wall = Math.max(Date.now(), mw + 1);
    let counter = 0;
    if (wall === lw) counter = Math.max(counter, lc + 1);
    if (wall === mw) counter = Math.max(counter, mc + 1);
    this.sql.exec("INSERT INTO meta (key, value) VALUES ('agentClock', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", `${wall}:${counter}`);
    return `${String(wall).padStart(16, "0")}-${counter.toString(16).padStart(4, "0")}-${device}`;
  }

  // MARK: - Shares

  /**
   * Claims `slug` for `pageId`. A slug another page holds is refused while
   * that page still points at it (its `share` field); a stale claim moves.
   */
  claimShare(slug: string, pageId: string): boolean {
    const rows = this.sql.exec<{ page_id: string }>("SELECT page_id FROM shares WHERE slug = ?", slug).toArray();
    if (rows.length && rows[0].page_id !== pageId && this.shareFieldSlug(rows[0].page_id) === slug) return false;
    this.sql.exec(
      `INSERT INTO shares (slug, page_id, updated_at) VALUES (?, ?, ?)
       ON CONFLICT(slug) DO UPDATE SET page_id = excluded.page_id, updated_at = excluded.updated_at`,
      slug, pageId, Date.now(),
    );
    return true;
  }

  dropShare(slug: string) {
    this.sql.exec("DELETE FROM shares WHERE slug = ?", slug);
  }

  /** The slug a page's synced `share` field names, or null (off, trashed, deleted). */
  private shareFieldSlug(pageId: string): string | null {
    const rows = this.sql
      .exec<{ fields: string; deleted: number }>("SELECT fields, deleted FROM entities WHERE entity = 'page' AND id = ?", pageId)
      .toArray();
    if (!rows.length || rows[0].deleted) return null;
    const f = JSON.parse(rows[0].fields) as { share?: unknown; trashedAt?: unknown };
    if (typeof f.share !== "string" || (f.trashedAt !== null && f.trashedAt !== undefined)) return null;
    return f.share.slice(f.share.indexOf(":") + 1);
  }

  /**
   * Share GC: a share whose page no longer points at it (turned off on a
   * device that was offline, page trashed or deleted) is removed with its
   * copied images. A share uploaded in the last hour is kept: its page's
   * op may still be on the way.
   */
  async collectShares(): Promise<number> {
    const env = this.env as Env;
    if (!env.BLOBS) return 0;
    const cutoff = Date.now() - 3_600_000;
    let removed = 0;
    const live = new Set<string>();
    for (const r of this.sql.exec<{ slug: string; page_id: string; updated_at: number }>("SELECT slug, page_id, updated_at FROM shares").toArray()) {
      if (this.shareFieldSlug(r.page_id) === r.slug || r.updated_at > cutoff) {
        live.add(r.slug);
        continue;
      }
      await deletePrefix(env.BLOBS, `share/${r.slug}/`);
      this.dropShare(r.slug);
      removed++;
    }
    // Files under share/ with no record at all (an interrupted upload).
    let cursor: string | undefined;
    do {
      const list = await env.BLOBS.list({ prefix: "share/", cursor, limit: 1000 });
      const doomed = list.objects
        .filter((o) => !live.has(o.key.split("/")[1]) && o.uploaded.getTime() < cutoff)
        .map((o) => o.key);
      if (doomed.length) await env.BLOBS.delete(doomed);
      cursor = list.truncated ? list.cursor : undefined;
    } while (cursor);
    return removed;
  }

  /** Counts for /api/health-style checks (authenticated). */
  stats(): { shares: number; collections: number } {
    const shares = this.sql.exec<{ n: number }>("SELECT count(*) AS n FROM shares").one().n;
    let collections = 0;
    for (const r of this.sql.exec<{ fields: string }>("SELECT fields FROM entities WHERE entity = 'page' AND deleted = 0")) {
      if ((JSON.parse(r.fields) as { kind?: string }).kind === "collection") collections++;
    }
    return { shares, collections };
  }

  // MARK: - HTTP and WebSocket (the Worker forwards authenticated requests)

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const device = request.headers.get("X-Bit-Device") ?? "";
    const since = Math.max(0, Number(url.searchParams.get("since") ?? "0") || 0);

    // The Worker authenticated the token, but a revoke may have landed since: check again here, where
    // a revoke also closes the device's sockets, so no socket outlives its device.
    const live = this.isLiveDevice(device);
    if (request.headers.get("Upgrade") === "websocket") {
      const pair = new WebSocketPair();
      const [client, server] = Object.values(pair);
      if (!live) {
        server.accept();
        server.close(4001, "revoked");
        return new Response(null, { status: 101, webSocket: client });
      }
      // Hibernation API, tagged with the device so a revoke can close it.
      this.ctx.acceptWebSocket(server, [device]);
      this.sendBacklog(server, since);
      return new Response(null, { status: 101, webSocket: client });
    }

    if (!live) return new Response("unauthorized", { status: 401 });
    if (url.pathname === "/api/ops") {
      const floor = this.floor();
      if (since < floor) return Response.json({ reset: true, floor });
      this.noteAck(device, since);
      return Response.json({ ops: this.opsSince(since, PAGE_SIZE), head: this.head() });
    }
    if (url.pathname === "/api/snapshot") {
      return Response.json(this.snapshot());
    }
    return new Response("not found", { status: 404 });
  }

  private sendBacklog(ws: WebSocket, since: number) {
    const floor = this.floor();
    if (since < floor) {
      ws.send(JSON.stringify({ type: "reset", floor }));
      return;
    }
    const head = this.head();
    let from = since;
    // Always send at least one message, so the client knows the head.
    do {
      const ops = this.opsSince(from, PAGE_SIZE);
      ws.send(JSON.stringify({ type: "ops", ops, head }));
      if (ops.length === 0) break;
      from = ops[ops.length - 1].seq;
    } while (from < head);
  }

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    const device = this.ctx.getTags(ws)[0] ?? "";
    let msg: ClientMessage;
    try {
      msg = JSON.parse(typeof message === "string" ? message : new TextDecoder().decode(message));
    } catch {
      ws.send(JSON.stringify({ type: "error", error: "bad json" }));
      return;
    }
    if (msg.type === "ack" && typeof msg.seq === "number") {
      this.noteAck(device, msg.seq);
      return;
    }
    if (msg.type !== "push" || !Array.isArray(msg.ops) || msg.ops.length > MAX_OPS_PER_PUSH) {
      ws.send(JSON.stringify({ type: "error", error: "unknown message" }));
      return;
    }

    const { acks, fresh } = this.append(msg.ops, device);
    ws.send(JSON.stringify({ type: "ack", acks }));
    this.broadcast(fresh, ws);
  }

  /** New ops to every connected device but `except` (the sender, which got its acks). */
  private broadcast(fresh: SeqOp[], except: WebSocket | null) {
    if (fresh.length === 0) return;
    const payload = JSON.stringify({ type: "ops", ops: fresh, head: this.head() });
    for (const other of this.ctx.getWebSockets()) {
      if (other !== except) {
        try { other.send(payload); } catch { /* closing socket; it will catch up with ?since= */ }
      }
    }
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string): Promise<void> {
    try { ws.close(code, reason); } catch { /* already closed */ }
  }

  // MARK: - Log

  /**
   * Appends unseen, valid ops in one transaction and folds them into the
   * snapshot. Re-sent ops (same opId) are acked with their original seq.
   * Invalid ops are acked with an error (the client drops them; resending
   * would never succeed).
   */
  private append(ops: unknown[], device: string): { acks: { opId: string; seq?: number; error?: string }[]; fresh: SeqOp[] } {
    const acks: { opId: string; seq?: number; error?: string }[] = [];
    const fresh: SeqOp[] = [];
    const now = Date.now();
    this.ctx.storage.transactionSync(() => {
      for (const raw of ops) {
        const error = invalid(raw);
        const opId = typeof (raw as Op)?.opId === "string" ? (raw as Op).opId : "";
        if (error) {
          acks.push({ opId, error });
          continue;
        }
        const op = raw as Op;
        const existing = this.sql.exec<{ seq: number }>("SELECT seq FROM ops WHERE op_id = ?", op.opId).toArray();
        if (existing.length > 0) {
          acks.push({ opId: op.opId, seq: existing[0].seq });
          continue;
        }
        const row = this.sql
          .exec<{ seq: number }>(
            "INSERT INTO ops (op_id, entity, id, fields, hlc, device, at) VALUES (?, ?, ?, ?, ?, ?, ?) RETURNING seq",
            op.opId, op.entity, op.id, JSON.stringify(op.fields), op.hlc, op.device || device, now,
          )
          .one();
        this.fold(op, row.seq);
        acks.push({ opId: op.opId, seq: row.seq });
        fresh.push({ ...op, seq: row.seq });
      }
    });
    return { acks, fresh };
  }

  /**
   * Per-field last-writer-wins into the entity snapshot. A delete is a floor (the same rule
   * as the apps'): every field older than the newest delete goes; the entity is deleted while no
   * create newer than that delete survives; fields newer than it are kept (hidden while deleted),
   * so a create newer than the delete (today's note opened again) brings them back. Any arrival
   * order of the same ops gives the same entity.
   */
  private fold(op: Op, seq: number) {
    const rows = this.sql
      .exec<{ fields: string; clocks: string; deleted: number }>("SELECT fields, clocks, deleted FROM entities WHERE entity = ? AND id = ?",
        op.entity, op.id)
      .toArray();
    const fields: Record<string, unknown> = rows.length ? JSON.parse(rows[0].fields) : {};
    const clocks: Record<string, string> = rows.length ? JSON.parse(rows[0].clocks) : {};
    let deleted = rows.length ? rows[0].deleted : 0;
    if (op.fields.deleted === true) {
      const floor = clocks.deleted && clocks.deleted > op.hlc ? clocks.deleted : op.hlc;
      clocks.deleted = floor;
      for (const [k, c] of Object.entries(clocks)) {
        if (k !== "deleted" && c < floor) {
          delete clocks[k];
          delete fields[k];
        }
      }
      deleted = "createdAt" in fields ? 0 : 1;
    } else {
      if (clocks.deleted && !(op.hlc > clocks.deleted)) return;
      for (const [k, v] of Object.entries(op.fields)) {
        if (!clocks[k] || op.hlc > clocks[k]) {
          fields[k] = v;
          clocks[k] = op.hlc;
        }
      }
      if (deleted && "kind" in op.fields && "createdAt" in op.fields) deleted = 0;
    }
    this.sql.exec(
      `INSERT INTO entities (entity, id, fields, clocks, deleted, seq) VALUES (?, ?, ?, ?, ?, ?)
       ON CONFLICT(entity, id) DO UPDATE SET fields = excluded.fields, clocks = excluded.clocks,
         deleted = excluded.deleted, seq = excluded.seq`,
      op.entity, op.id, JSON.stringify(fields), JSON.stringify(clocks), deleted, seq,
    );
  }

  private snapshot() {
    const head = this.head();
    const entities = this.sql
      .exec<{ entity: string; id: string; fields: string; clocks: string; deleted: number }>(
        "SELECT entity, id, fields, clocks, deleted FROM entities ORDER BY seq")
      .toArray()
      .map((r) => ({ entity: r.entity, id: r.id, fields: JSON.parse(r.fields), clocks: JSON.parse(r.clocks), deleted: r.deleted === 1 }));
    return { entities, seq: head };
  }

  private opsSince(since: number, limit: number): SeqOp[] {
    return this.sql
      .exec<{ seq: number; op_id: string; entity: string; id: string; fields: string; hlc: string; device: string }>(
        "SELECT seq, op_id, entity, id, fields, hlc, device FROM ops WHERE seq > ? ORDER BY seq LIMIT ?",
        since, limit,
      )
      .toArray()
      .map((r) => ({ seq: r.seq, opId: r.op_id, entity: r.entity, id: r.id, fields: JSON.parse(r.fields), hlc: r.hlc, device: r.device }));
  }

  /** The highest seq ever assigned (survives compaction: AUTOINCREMENT never reuses). */
  private head(): number {
    const row = this.sql.exec<{ seq: number }>("SELECT seq FROM sqlite_sequence WHERE name = 'ops'").toArray();
    return row.length ? row[0].seq : 0;
  }

  private floor(): number {
    const row = this.sql.exec<{ value: string }>("SELECT value FROM meta WHERE key = 'floor'").toArray();
    return row.length ? Number(row[0].value) : 0;
  }

  // MARK: - Compaction

  private noteAck(device: string, seq: number) {
    if (!device || !Number.isFinite(seq)) return;
    this.sql.exec("UPDATE devices SET acked_seq = MAX(acked_seq, ?), last_seen = ? WHERE id = ?", Math.min(seq, this.head()), Date.now(), device);
    this.scheduleCompaction();
  }

  private async scheduleCompaction() {
    if ((await this.ctx.storage.getAlarm()) === null) await this.ctx.storage.setAlarm(Date.now() + 60 * 60_000);
  }

  async alarm(): Promise<void> {
    // Kept redeem replies hold a token: gone after five minutes, whatever else the alarm does.
    this.sql.exec("DELETE FROM redeem_replies WHERE expires_at < ?", Date.now());
    const next = this.sql.exec<{ at: number | null }>("SELECT MIN(expires_at) AS at FROM redeem_replies").one().at;
    if (next !== null) await this.ctx.storage.setAlarm(Math.max(next, Date.now()) + 1000);
    await this.backup();
    this.compact();
    await this.collectBlobs();
    await this.collectShares();
  }

  /**
   * Backups: once a day (on days with activity: the alarm only runs
   * then), the whole snapshot — every entity's fields and clocks, and the seq
   * it covers — gzipped to R2 as `backup/<YYYY-MM-DD>.json.gz`; 30 days kept.
   * Blobs are content-addressed and outlive their references by a week, so a
   * restore within that window has its images. Taken before compaction.
   */
  async backup(force = false): Promise<string | null> {
    const env = this.env as Env;
    if (!env.BLOBS) return null;
    const day = new Date().toISOString().slice(0, 10);
    const last = this.sql.exec<{ value: string }>("SELECT value FROM meta WHERE key = 'lastBackup'").toArray()[0]?.value;
    if (!force && last === day) return null;
    const json = JSON.stringify({ version: 1, at: Date.now(), devices: this.listDevices().length, ...this.snapshot() });
    const gz = new Response(new Blob([json]).stream().pipeThrough(new CompressionStream("gzip")));
    const key = `backup/${day}.json.gz`;
    await env.BLOBS.put(key, await gz.arrayBuffer(), { httpMetadata: { contentType: "application/json", contentEncoding: "gzip" } });
    this.sql.exec("INSERT INTO meta (key, value) VALUES ('lastBackup', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", day);
    const cutoff = new Date(Date.now() - 30 * 86_400_000).toISOString().slice(0, 10);
    const old = await env.BLOBS.list({ prefix: "backup/", limit: 1000 });
    const doomed = old.objects.map((o) => o.key).filter((k) => k.slice(7, 17) < cutoff);
    if (doomed.length) await env.BLOBS.delete(doomed);
    return key;
  }

  /** Backups kept in R2, newest first (for /api/stats). */
  async backups(): Promise<string[]> {
    const env = this.env as Env;
    if (!env.BLOBS) return [];
    const list = await env.BLOBS.list({ prefix: "backup/", limit: 1000 });
    return list.objects.map((o) => o.key.slice(7, 17)).sort().reverse();
  }

  /**
   * Blob GC: an attachment no live page body (or kept revision) references,
   * uploaded more than a week ago, is deleted. The week covers an upload that
   * reached R2 before its op reached the log.
   */
  async collectBlobs(): Promise<number> {
    const env = this.env as Env;
    if (!env.BLOBS) return 0;
    const referenced = new Set<string>();
    const re = /blob:([0-9a-f]{64})/g;
    for (const row of this.sql.exec<{ fields: string }>("SELECT fields FROM entities WHERE deleted = 0")) {
      const body = (JSON.parse(row.fields) as { body?: unknown }).body;
      if (typeof body === "string") for (const m of body.matchAll(re)) referenced.add(m[1]);
    }
    const cutoff = Date.now() - 7 * 86_400_000;
    let deleted = 0;
    let cursor: string | undefined;
    do {
      const list = await env.BLOBS.list({ cursor, limit: 1000 });
      // Only blobs (a bare SHA-256 key): share pages and their image copies live under share/.
      const doomed = list.objects
        .filter((o) => /^[0-9a-f]{64}$/.test(o.key) && !referenced.has(o.key) && o.uploaded.getTime() < cutoff)
        .map((o) => o.key);
      if (doomed.length) {
        await env.BLOBS.delete(doomed);
        deleted += doomed.length;
      }
      cursor = list.truncated ? list.cursor : undefined;
    } while (cursor);
    return deleted;
  }

  /**
   * Deletes ops every active device has applied. The snapshot already holds
   * their effect, so a device that fell further behind (or a new one)
   * bootstraps from it. Returns the new floor.
   */
  compact(): number {
    const now = Date.now();
    const row = this.sql
      .exec<{ m: number | null }>("SELECT MIN(acked_seq) AS m FROM devices WHERE revoked_at IS NULL AND last_seen > ?", now - STALE_DEVICE_MS)
      .one();
    const target = row.m ?? 0;
    if (target <= this.floor()) return this.floor();
    this.ctx.storage.transactionSync(() => {
      this.sql.exec("DELETE FROM ops WHERE seq <= ?", target);
      this.sql.exec("INSERT INTO meta (key, value) VALUES ('floor', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", String(target));
    });
    return target;
  }
}

// MARK: - Worker

function vault(env: Env) {
  // One person, one vault.
  return env.VAULT.getByName("vault");
}

function bearer(request: Request): string {
  const h = request.headers.get("Authorization") ?? "";
  return h.startsWith("Bearer ") ? h.slice(7).trim() : "";
}

async function signIn(request: Request, env: Env, url: URL): Promise<Response> {
  let email: string | null = null;
  if (env.ACCESS_TEAM_DOMAIN && env.ACCESS_AUD) {
    const jwt = request.headers.get("Cf-Access-Jwt-Assertion") ?? "";
    const identity = jwt ? await verifyAccessJWT(jwt, env.ACCESS_TEAM_DOMAIN, env.ACCESS_AUD) : null;
    email = identity?.email ?? null;
  } else if (env.DEV_AUTH === "1") {
    email = "dev@localhost";
  }
  if (!email) return new Response("forbidden", { status: 403 });

  const name = (url.searchParams.get("name") ?? "Device").slice(0, 80);
  const { id, token } = await vault(env).mintDevice(name, email);
  if (env.DEV_AUTH === "1" && url.searchParams.get("format") === "json") {
    return Response.json({ device: id, token });
  }
  // Only ever hand the token to the app's own URL scheme: never an open redirect.
  const redirect = new URL(url.searchParams.get("redirect") ?? "bit://auth");
  if (redirect.protocol !== "bit:") return new Response("bad redirect", { status: 400 });
  redirect.searchParams.set("token", token);
  redirect.searchParams.set("device", id);
  return new Response(null, { status: 302, headers: { Location: redirect.toString(), "Cache-Control": "no-store" } });
}

/**
 * The clock codes are checked against. `DEV_CLOCK=1` (tests under `wrangler dev` only; never set in
 * production) lets an `X-Bit-Now` header set it, so expiry is testable without waiting an hour.
 */
function clock(request: Request, env: Env): number {
  const at = env.DEV_CLOCK === "1" ? Number(request.headers.get("X-Bit-Now")) : NaN;
  return Number.isFinite(at) && at > 0 ? at : Date.now();
}

const NO_STORE = { "Cache-Control": "no-store" };

/** `POST /api/redeem {code, name, request}` → `{device, token, recovery?}` (setup.ts). */
async function redeem(request: Request, env: Env, setup: boolean): Promise<Response> {
  // Only a JSON body: a cross-site page can send text/plain without a preflight, and must not spend
  // anyone's failures (OWASP CSRF cheat sheet, "disallowing simple content types").
  const type = request.headers.get("Content-Type") ?? "";
  if (!/^application\/json\s*(;|$)/i.test(type)) {
    return Response.json({ error: "Send the code as application/json." }, { status: 415, headers: NO_STORE });
  }
  let body: { code?: unknown; name?: unknown; request?: unknown };
  try { body = await request.json(); } catch { return Response.json({ error: "The body isn’t JSON." }, { status: 400 }); }
  if (typeof body !== "object" || body === null) return Response.json({ error: "Enter a code." }, { status: 400 });
  if (typeof body.code !== "string" || body.code.length > 200 || !normalizeCode(body.code)) {
    return Response.json({ error: "Enter a code." }, { status: 400 });
  }
  const nonce = body.request;
  if (typeof nonce !== "string" || !REQUEST_ID.test(nonce)) {
    return Response.json({ error: "`request` is 16 to 64 letters, digits, - or _." }, { status: 400 });
  }
  const name = typeof body.name === "string" ? body.name.normalize("NFC").replace(/[\u0000-\u001f]/g, " ").trim().slice(0, 80) : "";
  // On Cloudflare the edge sets CF-Connecting-IP; off it (Docker) the client can, so the Vault also
  // keeps a budget for every address together (https://developers.cloudflare.com/fundamentals/reference/http-headers/#cf-connecting-ip).
  const address = addressKey(request.headers.get("CF-Connecting-IP"));
  const r = await vault(env).redeem(body.code, name || "Device", address, setup, nonce, clock(request, env));
  if (r.status === 200 && setup) claimedSeen = true;
  if (r.error) return Response.json({ error: r.error }, { status: r.status, headers: NO_STORE });
  return Response.json({ device: r.device, token: r.token, ...(r.recovery ? { recovery: r.recovery } : {}) }, { headers: NO_STORE });
}

/** Set once this isolate has seen the vault claimed: a claim never goes back, so health and `/` stop asking the Vault. */
let claimedSeen = false;

async function claimed(env: Env): Promise<boolean> {
  if (!claimedSeen) claimedSeen = await vault(env).isClaimed();
  return claimedSeen;
}

const MAX_BLOB_BYTES = 50 * 1024 * 1024;

/** Attachments: content-addressed, so a PUT of an existing hash is a no-op. */
async function blobs(request: Request, env: Env, sha: string): Promise<Response> {
  if (!env.BLOBS) return new Response("no blob storage", { status: 501 });
  switch (request.method) {
    case "HEAD": {
      const head = await env.BLOBS.head(sha);
      return new Response(null, { status: head ? 200 : 404 });
    }
    case "GET": {
      const object = await env.BLOBS.get(sha);
      if (!object) return new Response("not found", { status: 404 });
      const headers = new Headers({ "Cache-Control": "private, max-age=31536000, immutable", ETag: `"${sha}"` });
      object.writeHttpMetadata(headers);
      return new Response(object.body, { headers });
    }
    case "PUT": {
      if (await env.BLOBS.head(sha)) return new Response(null, { status: 204 });
      const length = Number(request.headers.get("Content-Length") ?? "0");
      if (length > MAX_BLOB_BYTES) return new Response("too large", { status: 413 });
      const data = await request.arrayBuffer();
      if (data.byteLength > MAX_BLOB_BYTES) return new Response("too large", { status: 413 });
      const digest = [...new Uint8Array(await crypto.subtle.digest("SHA-256", data))].map((b) => b.toString(16).padStart(2, "0")).join("");
      if (digest !== sha) return new Response("hash mismatch", { status: 400 });
      const type = (request.headers.get("Content-Type") ?? "application/octet-stream").slice(0, 100);
      await env.BLOBS.put(sha, data, { httpMetadata: { contentType: type } });
      return new Response(null, { status: 201 });
    }
    default:
      return new Response("method not allowed", { status: 405 });
  }
}

async function deletePrefix(bucket: R2Bucket, prefix: string) {
  let cursor: string | undefined;
  do {
    const list = await bucket.list({ prefix, cursor, limit: 1000 });
    if (list.objects.length) await bucket.delete(list.objects.map((o) => o.key));
    cursor = list.truncated ? list.cursor : undefined;
  } while (cursor);
}

const MAX_SHARE_HTML = 5 * 1024 * 1024;

/**
 * Share links. The device renders the page to HTML (the Worker
 * never parses markdown) and names the blobs it shows; each is copied from
 * the private blob store to `share/<slug>/b/<sha>`, so a share never exposes
 * the blob store itself and turning it off removes every copy.
 *
 * With `wait: true`, a page that names a blob the store doesn't have yet isn't
 * written: the answer (202) lists what's missing, the device uploads it and puts
 * again without `wait`, so a shared page doesn't point at an image that 404s.
 * Without `wait` the page is written at once.
 */
async function share(request: Request, env: Env, slug: string): Promise<Response> {
  if (!env.BLOBS) return new Response("no blob storage", { status: 501 });
  const stub = vault(env);
  const prefix = `share/${slug}/`;
  if (request.method === "DELETE") {
    await deletePrefix(env.BLOBS, prefix);
    await stub.dropShare(slug);
    return new Response(null, { status: 204 });
  }
  if (request.method !== "PUT") return new Response("method not allowed", { status: 405 });
  if (Number(request.headers.get("Content-Length") ?? "0") > MAX_SHARE_HTML + 64_000) return new Response("too large", { status: 413 });
  let body: { pageId?: unknown; html?: unknown; blobs?: unknown; wait?: unknown };
  try {
    body = await request.json();
  } catch {
    return new Response("bad json", { status: 400 });
  }
  const { pageId, html, blobs: list } = body;
  if (typeof pageId !== "string" || !/^[A-Za-z0-9_:.-]{1,80}$/.test(pageId)) return new Response("bad pageId", { status: 400 });
  if (typeof html !== "string" || html.length > MAX_SHARE_HTML) return new Response("bad html", { status: 400 });
  const shas = Array.isArray(list) ? list.filter((x): x is string => typeof x === "string" && /^[0-9a-f]{64}$/.test(x)).slice(0, 500) : [];
  if (!(await stub.claimShare(slug, pageId))) return new Response("slug taken", { status: 409 });

  const missing: string[] = [];
  for (const sha of shas) {
    if (await env.BLOBS.head(prefix + "b/" + sha)) continue;
    const object = await env.BLOBS.get(sha);
    if (!object) {
      missing.push(sha);
      continue;
    }
    await env.BLOBS.put(prefix + "b/" + sha, object.body, { httpMetadata: object.httpMetadata });
  }
  if (missing.length && body.wait === true) return Response.json({ url: `/s/${slug}`, missing }, { status: 202 });
  // Images and files the page no longer shows.
  const keep = new Set(shas.map((s) => prefix + "b/" + s));
  let cursor: string | undefined;
  do {
    const old = await env.BLOBS.list({ prefix: prefix + "b/", cursor, limit: 1000 });
    const stale = old.objects.map((o) => o.key).filter((k) => !keep.has(k));
    if (stale.length) await env.BLOBS.delete(stale);
    cursor = old.truncated ? old.cursor : undefined;
  } while (cursor);
  await env.BLOBS.put(prefix + "index.html", html, { httpMetadata: { contentType: "text/html; charset=utf-8" } });
  return Response.json({ url: `/s/${slug}`, missing });
}

const SHARE_HEADERS = {
  "X-Robots-Tag": "noindex, nofollow",
  "Referrer-Policy": "no-referrer",
  "X-Content-Type-Options": "nosniff",
};

/** `GET /s/<slug>` (and `/s/<slug>/b/<sha>`): public, outside Access, never indexed. */
async function servePublicShare(request: Request, env: Env, slug: string, sha: string | undefined): Promise<Response> {
  if (request.method !== "GET" && request.method !== "HEAD") return new Response("method not allowed", { status: 405 });
  if (!env.BLOBS) return new Response("not found", { status: 404, headers: SHARE_HEADERS });
  const object = await env.BLOBS.get(`share/${slug}/` + (sha ? `b/${sha}` : "index.html"));
  if (!object) {
    // A share link with nothing behind it: the page; a missing image or file stays plain.
    if (sha) return new Response("not found", { status: 404, headers: SHARE_HEADERS });
    return new Response(request.method === "HEAD" ? null : NOT_FOUND_HTML, { status: 404, headers: {
      ...SHARE_HEADERS, "Content-Type": "text/html; charset=utf-8", "Cache-Control": "public, max-age=30, must-revalidate",
      "Content-Security-Policy": "default-src 'none'; img-src 'self' data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    } });
  }
  const headers = new Headers(SHARE_HEADERS);
  object.writeHttpMetadata(headers);
  if (sha) {
    headers.set("Cache-Control", "public, max-age=86400");
    // A file (PDF, zip…) downloads; the link names it (`download`).
    if (!(object.httpMetadata?.contentType ?? "").startsWith("image/")) headers.set("Content-Disposition", "attachment");
  } else {
    // Live pages change: revalidate, briefly cached.
    headers.set("Cache-Control", "public, max-age=30, must-revalidate");
    headers.set("Content-Security-Policy",
      "default-src 'none'; img-src 'self' data:; style-src 'unsafe-inline'; font-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
  }
  return new Response(request.method === "HEAD" ? null : object.body, { headers });
}

/** Today in the agent's time zone (Cloudflare's guess from its address), for `append_daily` without a date. */
function today(request: Request): string {
  const tz = (request as Request & { cf?: { timezone?: string } }).cf?.timezone;
  try {
    return new Intl.DateTimeFormat("en-CA", { timeZone: tz || "UTC", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());
  } catch {
    return new Date().toISOString().slice(0, 10);
  }
}

const MAX_AGENT_REQUEST = 80 * 1024 * 1024;

/**
 * `POST /api/agent/<tool>` and `POST /mcp`. The Vault checks the
 * token on every call; the Worker only stores an import's attachments in R2
 * first, so the Vault's call carries hashes, not megabytes of base64.
 */
async function agentAPI(request: Request, env: Env, url: URL): Promise<Response> {
  const token = bearer(request);
  const unauthorized = () => Response.json({ error: { code: "unauthorized", message: "Authorization: Bearer <agent token> (Settings ▸ Agents)" } },
    { status: 401, headers: { "WWW-Authenticate": 'Bearer realm="bit"' } });
  if (!token) return unauthorized();
  // A browser page must not drive the API (DNS rebinding): only same-origin or no Origin.
  const origin = request.headers.get("Origin");
  if (origin && origin !== url.origin) return new Response("forbidden origin", { status: 403 });
  if (Number(request.headers.get("Content-Length") ?? "0") > MAX_AGENT_REQUEST) return new Response("too large", { status: 413 });
  const stub = vault(env);
  const day = today(request);
  const call = async (tool: string, args: Record<string, unknown>): Promise<AgentReply> => {
    if (tool === "import") {
      try {
        args = await prepareImport(args, env.BLOBS ? async (sha, data, mime) => {
          if (!(await env.BLOBS.head(sha))) await env.BLOBS.put(sha, data, { httpMetadata: { contentType: mime } });
        } : null);
      } catch (e) {
        if (e instanceof ToolError) return { status: 400, error: { code: e.code, message: e.message } };
        throw e;
      }
    }
    return stub.agentCall(token, tool, args, day);
  };

  if (url.pathname === "/mcp") {
    if (!(await stub.authenticateAgent(token))) return unauthorized();
    return mcp(request, call);
  }
  const tool = url.pathname.slice("/api/agent/".length);
  if (request.method !== "POST") return new Response("method not allowed", { status: 405, headers: { Allow: "POST" } });
  let args: unknown = {};
  const text = await request.text();
  if (text.trim()) {
    try { args = JSON.parse(text); } catch { return Response.json({ error: { code: "invalid", message: "The body isn't JSON" } }, { status: 400 }); }
  }
  if (typeof args !== "object" || args === null || Array.isArray(args)) {
    return Response.json({ error: { code: "invalid", message: "The body is a JSON object of arguments" } }, { status: 400 });
  }
  const r = await call(tool, args as Record<string, unknown>);
  if (r.status === 401) return unauthorized();
  return Response.json(r.error ? { error: r.error } : r.result, { status: r.status, headers: { "Cache-Control": "no-store" } });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const mode = authMode(env);
    const setup = mode === "setup";
    if (url.pathname === "/api/health") {
      // `auth`: how a new device signs in. `claimed`: a setup-code server already has its owner.
      // Half-configured Access: no new sign-ins until it is fixed (setup.ts).
      if (mode === "misconfigured") {
        return Response.json({ ok: false, protocol: PROTOCOL, auth: "access", error: MISCONFIGURED }, { status: 503 });
      }
      return Response.json({ ok: true, protocol: PROTOCOL, auth: setup ? "setup" : "access",
        ...(setup ? { claimed: await claimed(env) } : {}) });
    }
    const signInRoute = url.pathname === "/api/auth/device" || url.pathname === "/api/redeem";
    if (mode === "misconfigured" && (signInRoute || url.pathname === "/")) {
      return Response.json({ error: MISCONFIGURED }, { status: 503, headers: NO_STORE });
    }
    if (url.pathname === "/api/auth/device" && request.method === "GET") return signIn(request, env, url);
    // Outside `/api/auth`, which Access covers on a server behind Access: a new device has no Access session.
    if (url.pathname === "/api/redeem" && request.method === "POST") {
      return redeem(request, env, setup);
    }
    // A self-hosted server's own page: the setup code until it is claimed. Behind Access, `/` stays a 404.
    if (url.pathname === "/" && setup && (request.method === "GET" || request.method === "HEAD")) {
      if (request.method === "HEAD" || claimedSeen) return serverPage(url.origin, null);
      const code = await vault(env).setupCode(clock(request, env));
      if (code === null) claimedSeen = true;
      return serverPage(url.origin, code);
    }
    const shared = url.pathname.match(/^\/s\/([A-Za-z0-9-]{3,64})(?:\/b\/([0-9a-f]{64}))?\/?$/);
    if (shared && SLUG.test(shared[1])) return servePublicShare(request, env, shared[1], shared[2]);

    // The agent API: its own tokens, never a device's.
    if (url.pathname === "/mcp" || url.pathname.startsWith("/api/agent/")) return agentAPI(request, env, url);

    if (!url.pathname.startsWith("/api/")) return new Response("not found", { status: 404 });
    const stub = vault(env);
    const device = await stub.authenticate(bearer(request));
    if (!device) {
      // A WebSocket client only sees the close code, so accept and close with 4001.
      if (request.headers.get("Upgrade") === "websocket") {
        const pair = new WebSocketPair();
        const [client, server] = Object.values(pair);
        server.accept();
        server.close(4001, "unauthorized");
        return new Response(null, { status: 101, webSocket: client });
      }
      return new Response("unauthorized", { status: 401 });
    }

    if (url.pathname === "/api/devices" && request.method === "GET") {
      return Response.json({ devices: await stub.listDevices(), current: device });
    }
    const revoke = url.pathname.match(/^\/api\/devices\/([0-9a-f-]{36})$/);
    if (revoke && request.method === "DELETE") {
      return (await stub.revokeDevice(revoke[1])) ? new Response(null, { status: 204 }) : new Response("not found", { status: 404 });
    }
    if (url.pathname === "/api/pair" && request.method === "POST") {
      return Response.json(await stub.pairCode(device, clock(request, env)), { status: 201, headers: NO_STORE });
    }
    // A new recovery code (setup-code mode; Access servers have none). The old one stops working.
    if (url.pathname === "/api/recovery" && request.method === "POST" && setup) {
      return Response.json({ recovery: await stub.newRecovery(device, clock(request, env)) }, { headers: NO_STORE });
    }
    if (url.pathname === "/api/vault" && request.method === "GET") {
      return Response.json({ size: await stub.vaultSize() }, { headers: { "Cache-Control": "no-store" } });
    }
    if (url.pathname === "/api/peer-key" && request.method === "GET") {
      return Response.json(await stub.peerKey(), { headers: { "Cache-Control": "no-store" } });
    }
    const blob = url.pathname.match(/^\/api\/blobs\/([0-9a-f]{64})$/);
    if (blob) return blobs(request, env, blob[1]);
    const shareRoute = url.pathname.match(/^\/api\/share\/([A-Za-z0-9-]{3,64})$/);
    if (shareRoute && SLUG.test(shareRoute[1])) return share(request, env, shareRoute[1]);
    if (url.pathname === "/api/agents") {
      if (request.method === "GET") return Response.json({ agents: await stub.listAgents() });
      if (request.method === "POST") {
        let body: { name?: unknown; scope?: unknown };
        try { body = await request.json(); } catch { return new Response("bad json", { status: 400 }); }
        if (typeof body.name !== "string" || !body.name.trim()) return new Response("name required", { status: 400 });
        if (body.scope !== "read" && body.scope !== "write") return new Response("scope is read or write", { status: 400 });
        const minted = await stub.mintAgent(body.name, body.scope, device);
        return Response.json(minted, { status: 201, headers: { "Cache-Control": "no-store" } });
      }
      return new Response("method not allowed", { status: 405 });
    }
    const agentRoute = url.pathname.match(/^\/api\/agents\/([0-9a-f-]{36})$/);
    if (agentRoute && request.method === "DELETE") {
      return (await stub.revokeAgent(agentRoute[1])) ? new Response(null, { status: 204 }) : new Response("not found", { status: 404 });
    }
    if (url.pathname === "/api/stats" && request.method === "GET") return Response.json({ ...(await stub.stats()), backups: await stub.backups() });
    // A backup now (a device token is enough; it only writes a copy).
    if (url.pathname === "/api/backup" && request.method === "POST") return Response.json({ key: await stub.backup(true) });
    if (url.pathname === "/api/sync" || url.pathname === "/api/ops" || url.pathname === "/api/snapshot") {
      const headers = new Headers(request.headers);
      headers.set("X-Bit-Device", device);
      return stub.fetch(new Request(request, { headers }));
    }
    return new Response("not found", { status: 404 });
  },
} satisfies ExportedHandler<Env>;
