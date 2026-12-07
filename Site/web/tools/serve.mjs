// Serves dist/ the way the Cloudflare Worker's assets do: /features -> features.html, /ko -> ko.html,
// unknown paths -> the nearest 404.html. For renders only. Usage: node tools/serve.mjs [port]
import { createServer } from "node:http";
import { readFile, stat } from "node:fs/promises";
import { join, extname, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const dist = join(dirname(fileURLToPath(import.meta.url)), "../dist");
const types = { ".html": "text/html; charset=utf-8", ".css": "text/css", ".js": "text/javascript", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".avif": "image/avif", ".woff2": "font/woff2", ".xml": "application/xml", ".ico": "image/x-icon", ".json": "application/json" };
const isFile = async (p) => (await stat(p).catch(() => null))?.isFile() ?? false;

export function serve(port = 0) {
  const server = createServer(async (req, res) => {
    const path = decodeURIComponent(new URL(req.url, "http://x").pathname).replace(/\/$/, "") || "/";
    const tries = path === "/" ? ["index.html"] : [path.slice(1), path.slice(1) + ".html", path.slice(1) + "/index.html"];
    for (const t of tries) {
      const p = join(dist, t);
      if (p.startsWith(dist) && await isFile(p)) { res.writeHead(200, { "content-type": types[extname(p)] ?? "application/octet-stream" }); return res.end(await readFile(p)); }
    }
    const nf = path.startsWith("/ko/") ? "ko/404.html" : "404.html";
    res.writeHead(404, { "content-type": types[".html"] }); res.end(await readFile(join(dist, nf)));
  });
  return new Promise((ok) => server.listen(port, "127.0.0.1", () => ok(server)));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const s = await serve(Number(process.argv[2] ?? 4321));
  console.log(`dist/ at http://127.0.0.1:${s.address().port}`);
}
