/**
 * The remote MCP endpoint (M8-4): `POST /mcp`, Streamable HTTP without
 * sessions or server-sent events (every request is answered with JSON), so
 * any MCP host that speaks HTTP can use bit's tools with a bearer agent
 * token. Methods: initialize, ping, tools/list, tools/call; notifications
 * are accepted (202).
 */

import { TOOLS } from "./agent";

const VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

interface RPC { jsonrpc?: unknown; id?: unknown; method?: unknown; params?: unknown }

export type ToolCall = (tool: string, args: Record<string, unknown>) => Promise<{ status: number; result?: unknown; error?: { code: string; message: string } }>;

const INSTRUCTIONS =
  "bit is a personal notes app. Pages are markdown: the first line is the title (# Title), links are [[Title|p:id]], " +
  "dates @2026-12-03, properties come and go as front matter or set_property. Search or list_tree first, read_page before " +
  "update_page, and pass the `updated` you read as baseUpdated so the owner's own edits are merged, not overwritten.";

function reply(id: unknown, result: unknown) {
  return { jsonrpc: "2.0", id, result };
}

function failure(id: unknown, code: number, message: string) {
  return { jsonrpc: "2.0", id: id ?? null, error: { code, message } };
}

async function handle(msg: RPC, call: ToolCall): Promise<object | null> {
  if (typeof msg !== "object" || msg === null || msg.jsonrpc !== "2.0" || typeof msg.method !== "string") {
    // A response from the client (we never ask it anything), or junk.
    return msg && typeof msg === "object" && "id" in msg && !("method" in msg) ? null : failure(msg?.id, -32600, "Invalid request");
  }
  const isNotification = !("id" in msg);
  const params = (msg.params && typeof msg.params === "object" ? msg.params : {}) as Record<string, unknown>;
  switch (msg.method) {
    case "initialize": {
      const asked = typeof params.protocolVersion === "string" ? params.protocolVersion : "";
      return reply(msg.id, {
        protocolVersion: VERSIONS.includes(asked) ? asked : VERSIONS[0],
        capabilities: { tools: { listChanged: false } },
        serverInfo: { name: "bit", title: "bit", version: "8.0.0" },
        instructions: INSTRUCTIONS,
      });
    }
    case "ping":
      return isNotification ? null : reply(msg.id, {});
    case "tools/list":
      return reply(msg.id, { tools: TOOLS.map(({ name, description, inputSchema, writes }) => ({
        name, description, inputSchema, annotations: { readOnlyHint: !writes, destructiveHint: false, openWorldHint: false },
      })) });
    case "tools/call": {
      const name = typeof params.name === "string" ? params.name : "";
      if (!TOOLS.some((t) => t.name === name)) return failure(msg.id, -32602, `Unknown tool: ${name}`);
      const args = params.arguments && typeof params.arguments === "object" && !Array.isArray(params.arguments)
        ? (params.arguments as Record<string, unknown>) : {};
      const r = await call(name, args);
      if (r.error) {
        return reply(msg.id, { content: [{ type: "text", text: JSON.stringify({ error: r.error }) }], isError: true });
      }
      const result: Record<string, unknown> = { content: [{ type: "text", text: JSON.stringify(r.result, null, 1) }] };
      if (r.result && typeof r.result === "object" && !Array.isArray(r.result)) result.structuredContent = r.result;
      return reply(msg.id, result);
    }
    default:
      if (isNotification) return null;   // notifications/initialized, notifications/cancelled, …
      return failure(msg.id, -32601, `Method not found: ${msg.method}`);
  }
}

/** One HTTP request to `/mcp` (already authenticated). */
export async function mcp(request: Request, call: ToolCall): Promise<Response> {
  if (request.method !== "POST") {
    // No server-to-client stream and no sessions in this stateless server.
    return new Response("method not allowed", { status: 405, headers: { Allow: "POST" } });
  }
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return Response.json(failure(null, -32700, "Parse error"), { status: 400 });
  }
  const batch = Array.isArray(body);
  const messages = (batch ? body : [body]) as RPC[];
  if (messages.length === 0 || messages.length > 50) return Response.json(failure(null, -32600, "Invalid request"), { status: 400 });
  const out: object[] = [];
  for (const m of messages) {
    const r = await handle(m, call);
    if (r) out.push(r);
  }
  if (out.length === 0) return new Response(null, { status: 202 });
  return Response.json(batch ? out : out[0], { headers: { "Cache-Control": "no-store" } });
}
