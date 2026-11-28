import { DurableObject } from "cloudflare:workers";

/**
 * bit sync server (PLAN §4–5).
 *
 * The Vault Durable Object is the op log: it assigns a monotonically increasing
 * `seq` to every op it has not seen (dedupe by `opId`), stores it in SQLite,
 * and broadcasts it to every connected device. It never merges; clients do.
 *
 * Protocol (JSON over WebSocket at /api/sync?since=<seq>):
 *   client → server  {type: "push", ops: Op[]}
 *   server → client  {type: "ack",  acks: {opId, seq}[]}        (to the sender)
 *   server → client  {type: "ops",  ops: SeqOp[], head}          (backlog on connect, then broadcasts)
 *   "ping" → "pong"  (answered without waking the object)
 * Plus GET /api/ops?since=<seq> for launch/foreground catch-up.
 *
 * M0 has no auth. M2 puts Cloudflare Access + device tokens in front (PLAN §6).
 */

export interface Env {
  VAULT: DurableObjectNamespace<Vault>;
}

/** A client op: per-field last-writer-wins, ordered by its hybrid logical clock. */
interface Op {
  opId: string;
  entity: string;
  id: string;
  fields: Record<string, unknown>;
  hlc: string;
  device: string;
}

interface SeqOp extends Op {
  seq: number;
}

type ClientMessage = { type: "push"; ops: Op[] };

const MAX_BACKLOG = 5000;

export class Vault extends DurableObject<Env> {
  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.blockConcurrencyWhile(async () => {
      this.ctx.storage.sql.exec(`
        CREATE TABLE IF NOT EXISTS ops (
          seq     INTEGER PRIMARY KEY AUTOINCREMENT,
          op_id   TEXT NOT NULL UNIQUE,
          entity  TEXT NOT NULL,
          id      TEXT NOT NULL,
          fields  TEXT NOT NULL,
          hlc     TEXT NOT NULL,
          device  TEXT NOT NULL,
          at      INTEGER NOT NULL
        )`);
    });
    // Keep-alives never wake a hibernating object.
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const since = Number(url.searchParams.get("since") ?? "0") || 0;

    if (request.headers.get("Upgrade") === "websocket") {
      const pair = new WebSocketPair();
      const [client, server] = Object.values(pair);
      // Hibernation API: the runtime holds the socket; the object can be evicted between messages.
      this.ctx.acceptWebSocket(server);
      server.send(JSON.stringify({ type: "ops", ops: this.opsSince(since), head: this.head() }));
      return new Response(null, { status: 101, webSocket: client });
    }

    if (url.pathname === "/api/ops") {
      return Response.json({ ops: this.opsSince(since), head: this.head() });
    }
    return new Response("not found", { status: 404 });
  }

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    let msg: ClientMessage;
    try {
      msg = JSON.parse(typeof message === "string" ? message : new TextDecoder().decode(message));
    } catch {
      ws.send(JSON.stringify({ type: "error", error: "bad json" }));
      return;
    }
    if (msg.type !== "push" || !Array.isArray(msg.ops)) {
      ws.send(JSON.stringify({ type: "error", error: "unknown message" }));
      return;
    }

    const { acks, fresh } = this.append(msg.ops);
    ws.send(JSON.stringify({ type: "ack", acks }));
    if (fresh.length > 0) {
      const payload = JSON.stringify({ type: "ops", ops: fresh, head: this.head() });
      for (const other of this.ctx.getWebSockets()) {
        if (other !== ws) {
          try { other.send(payload); } catch { /* closing socket; it will catch up with ?since= */ }
        }
      }
    }
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string): Promise<void> {
    ws.close(code, reason);
  }

  /** Appends unseen ops in one transaction. Re-sent ops (same opId) are acked with their original seq. */
  private append(ops: Op[]): { acks: { opId: string; seq: number }[]; fresh: SeqOp[] } {
    const acks: { opId: string; seq: number }[] = [];
    const fresh: SeqOp[] = [];
    const now = Date.now();
    this.ctx.storage.transactionSync(() => {
      for (const op of ops) {
        const existing = this.ctx.storage.sql
          .exec<{ seq: number }>("SELECT seq FROM ops WHERE op_id = ?", op.opId)
          .toArray();
        if (existing.length > 0) {
          acks.push({ opId: op.opId, seq: existing[0].seq });
          continue;
        }
        const row = this.ctx.storage.sql
          .exec<{ seq: number }>(
            "INSERT INTO ops (op_id, entity, id, fields, hlc, device, at) VALUES (?, ?, ?, ?, ?, ?, ?) RETURNING seq",
            op.opId, op.entity, op.id, JSON.stringify(op.fields ?? {}), op.hlc, op.device ?? "", now,
          )
          .one();
        acks.push({ opId: op.opId, seq: row.seq });
        fresh.push({ ...op, seq: row.seq });
      }
    });
    return { acks, fresh };
  }

  private opsSince(since: number): SeqOp[] {
    return this.ctx.storage.sql
      .exec<{ seq: number; op_id: string; entity: string; id: string; fields: string; hlc: string; device: string }>(
        "SELECT seq, op_id, entity, id, fields, hlc, device FROM ops WHERE seq > ? ORDER BY seq LIMIT ?",
        since, MAX_BACKLOG,
      )
      .toArray()
      .map((r) => ({ seq: r.seq, opId: r.op_id, entity: r.entity, id: r.id, fields: JSON.parse(r.fields), hlc: r.hlc, device: r.device }));
  }

  private head(): number {
    return this.ctx.storage.sql.exec<{ head: number }>("SELECT COALESCE(MAX(seq), 0) AS head FROM ops").one().head;
  }
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname === "/api/sync" || url.pathname === "/api/ops") {
      // One person, one vault. M2 derives the name from the authenticated identity.
      return env.VAULT.getByName("vault").fetch(request);
    }
    if (url.pathname === "/api/health") return Response.json({ ok: true });
    return new Response("not found", { status: 404 });
  },
} satisfies ExportedHandler<Env>;
