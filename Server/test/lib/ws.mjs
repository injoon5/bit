// A bare WebSocket client that reports the server's close frame as soon as it arrives. Node's WebSocket
// fires `close` only once the TCP connection ends, which wrangler dev's proxy delays after a
// server-initiated close of a hibernated socket; the close code is what the apps see.
import { randomBytes } from "node:crypto";
import { connect } from "node:net";

/** Opens `url` (ws://) with `headers`; resolves to {opened, closed}: `closed` resolves to the close code. */
export function openSocket(url, headers = {}) {
  const u = new URL(url);
  const sock = connect(Number(u.port), u.hostname);
  let buf = Buffer.alloc(0), upgraded = false, resolveOpen, rejectOpen, resolveClose;
  const opened = new Promise((res, rej) => { resolveOpen = res; rejectOpen = rej; });
  const closed = new Promise((res) => { resolveClose = res; });
  sock.on("connect", () => {
    const lines = [`GET ${u.pathname}${u.search} HTTP/1.1`, `Host: ${u.host}`, "Upgrade: websocket", "Connection: Upgrade",
      `Sec-WebSocket-Key: ${randomBytes(16).toString("base64")}`, "Sec-WebSocket-Version: 13",
      ...Object.entries(headers).map(([k, v]) => `${k}: ${v}`)];
    sock.write(lines.join("\r\n") + "\r\n\r\n");
  });
  sock.on("data", (d) => {
    buf = Buffer.concat([buf, d]);
    if (!upgraded) {
      const end = buf.indexOf("\r\n\r\n");
      if (end < 0) return;
      const status = buf.subarray(0, end).toString().split(" ")[1];
      if (status !== "101") { rejectOpen(new Error(`status ${status}`)); sock.destroy(); return; }
      upgraded = true;
      resolveOpen();
      buf = buf.subarray(end + 4);
    }
    // Unmasked server frames: [fin|opcode][len](ext len)(payload).
    while (buf.length >= 2) {
      let len = buf[1] & 0x7f, at = 2;
      if (len === 126) { if (buf.length < 4) return; len = buf.readUInt16BE(2); at = 4; }
      else if (len === 127) { if (buf.length < 10) return; len = Number(buf.readBigUInt64BE(2)); at = 10; }
      if (buf.length < at + len) return;
      const opcode = buf[0] & 0x0f, payload = buf.subarray(at, at + len);
      buf = buf.subarray(at + len);
      if (opcode === 0x8) { resolveClose(payload.length >= 2 ? payload.readUInt16BE(0) : 1005); sock.destroy(); return; }
    }
  });
  sock.on("error", (e) => { rejectOpen(e); resolveClose("error"); });
  sock.on("close", () => resolveClose("closed without a close frame"));
  return { opened, closed, destroy: () => sock.destroy() };
}
