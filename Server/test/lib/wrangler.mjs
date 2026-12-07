// A throwaway `wrangler dev` for tests that need their own vars or a restart on the same data.
// Not a test itself (tools/server-test.sh runs only test/*.mjs).
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const SERVER = join(dirname(fileURLToPath(import.meta.url)), "../..");

function freePort() {
  return new Promise((resolve, reject) => {
    const s = createServer();
    s.once("error", reject);
    s.listen(0, "127.0.0.1", () => { const { port } = s.address(); s.close(() => resolve(port)); });
  });
}

/** A scratch directory for `--persist-to`; `cleanup()` removes it. */
export function scratch() {
  const dir = mkdtempSync(join(tmpdir(), "bit-server-test-"));
  return { dir, cleanup: () => rmSync(dir, { recursive: true, force: true }) };
}

const running = new Set();
const stopAll = () => { for (const p of running) try { process.kill(-p.pid, "SIGTERM"); } catch {} };
process.on("exit", stopAll);
for (const sig of ["SIGINT", "SIGTERM"]) process.on(sig, () => { stopAll(); process.exit(1); });

/**
 * Starts `wrangler dev` on `persist` with exactly `vars` (every other var empty, so `.dev.vars` doesn't
 * leak in). Resolves to {base, stop} once the server answers.
 */
export async function wrangler(persist, vars) {
  const all = { DEV_AUTH: "", DEV_CLOCK: "", ACCESS_TEAM_DOMAIN: "", ACCESS_AUD: "", ...vars };
  const envFile = join(persist, `vars-${Date.now()}.env`);
  writeFileSync(envFile, Object.entries(all).map(([k, v]) => `${k}=${v}`).join("\n") + "\n");
  const [port, inspector] = [await freePort(), await freePort()];
  const child = spawn("npx", ["wrangler", "dev", "--port", String(port), "--inspector-port", String(inspector),
    "--persist-to", persist, "--env-file", envFile, "--show-interactive-dev-session=false", "--live-reload=false"],
    { cwd: SERVER, detached: true, stdio: ["ignore", "pipe", "pipe"] });
  running.add(child);
  let log = "";
  child.stdout.on("data", (d) => (log += d));
  child.stderr.on("data", (d) => (log += d));
  const base = `http://127.0.0.1:${port}`;
  const stop = () => new Promise((resolve) => {
    if (child.exitCode !== null) { running.delete(child); return resolve(); }
    child.once("exit", () => { running.delete(child); resolve(); });
    try { process.kill(-child.pid, "SIGTERM"); } catch { resolve(); }
  });
  for (let i = 0; i < 120; i++) {
    try { await fetch(base + "/api/health"); return { base, stop, log: () => log }; } catch {}
    if (child.exitCode !== null) break;
    await new Promise((r) => setTimeout(r, 500));
  }
  await stop();
  throw new Error(`wrangler dev didn't start:\n${log.slice(-2000)}`);
}
