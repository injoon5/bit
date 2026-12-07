/**
 * Sign-in without Cloudflare Access: setup, recovery and pairing codes.
 *
 * A server without `ACCESS_TEAM_DOMAIN` and `ACCESS_AUD` (and without
 * `DEV_AUTH=1`, which stands in for Access under `wrangler dev`) runs in
 * **setup-code mode**: a self-hosted Worker, with no var to set. Exactly one
 * of the two set is a typo, not a choice: sign-in answers 503 until it is
 * fixed (never setup codes, which would hand an Access vault to a stranger).
 * Every code is one redeem path, `POST /api/redeem {code, name, request}`
 * (outside `/api/auth`, which Access covers on a server behind Access), so a
 * later invite code is one more kind on it:
 *
 * - **setup**: while nobody has claimed the server, `/` shows one. Repeat
 *   visits show the same code for its hour; with ten minutes left the next
 *   visit gets a new one and the old one stays valid until it expires.
 *   Redeeming one claims the server: every setup code goes, and the reply
 *   carries the first device token and a recovery code. A vault with any
 *   device or op counts as claimed (one signed in through Access never had a
 *   setup code), so it never shows one.
 * - **recovery**: one per vault, shown once in the app. It signs a new device
 *   in when every device is lost; redeeming it mints the next one, shown once.
 *   A signed-in device can mint a new one (`POST /api/recovery`); the old one
 *   stops working.
 * - **pair**: minted by a signed-in device (`POST /api/pair`, Add Device),
 *   good for ten minutes and once. Works in both auth modes.
 *
 * `request` is a client nonce (16–64 of [A-Za-z0-9_-], required). A retry of the same
 * code with the same nonce within five minutes gets the same reply, so a
 * reply lost on the way doesn't strand a claimed server or a rotated
 * recovery code. The reply (token included) is kept that long, then deleted.
 *
 * The server keeps only SHA-256 hashes of codes and tokens, except the
 * current setup code until the claim and those five-minute replies. A
 * redeem whose body isn't `application/json` gets 415 before anything is
 * counted (a cross-site form can't spend anyone's failures). Failed redeems
 * are counted per address (10 per 10 minutes; IPv6 per /64) and for the
 * whole vault (200 an hour): off Cloudflare the client sets
 * `CF-Connecting-IP` itself, so only the vault-wide budget holds there. Codes
 * carry 60+ bits, so 200 an hour only stops floods.
 *
 * A server behind Access (`ACCESS_TEAM_DOMAIN` + `ACCESS_AUD`) keeps signing
 * in through `/api/auth/device` as before; it has no setup or recovery codes,
 * and `/` stays a 404.
 *
 * The page at `/` is Site/web's `server` and `server-setup` pages, built
 * (`npm run build` in Site/web), then baked into serverPage.ts from the repo root:
 *
 *   python3 -c "import json;s=lambda f:json.dumps(open('Site/web/dist/'+f).read().replace('7Q4K-M2XD-9TPA','{{SETUP_CODE}}').replace('https://bit-server.you.workers.dev','{{HOST}}'),ensure_ascii=False);open('Server/src/serverPage.ts','w').write('// Generated from Site/web/dist/server.html and server-setup.html (the one-liner in Server/src/setup.ts); edit Site/web/src/components/ServerPage.astro.\n// What a self-hosted server shows at /: {{SETUP_CODE}} and {{HOST}} are filled in per request.\nexport const SERVER_HTML = '+s('server.html')+';\nexport const SERVER_SETUP_HTML = '+s('server-setup.html')+';\n')"
 */
import { SERVER_HTML, SERVER_SETUP_HTML } from "./serverPage";

export type CodeKind = "setup" | "recovery" | "pair";

/** The protocol this server speaks (`GET /api/health`). Apps refuse a server older than they need. */
export const PROTOCOL = 2;

export const SETUP_CODE_MS = 60 * 60_000;
/** A visit with less than this left on the setup code gets the next one (the old one stays valid). */
export const SETUP_CODE_RENEW_MS = 10 * 60_000;
export const PAIR_CODE_MS = 10 * 60_000;
export const REDEEM_FAILURES = 10;
export const REDEEM_WINDOW_MS = 10 * 60_000;
/** Wrong codes from every address together, per hour. */
export const REDEEM_VAULT_FAILURES = 200;
export const REDEEM_VAULT_WINDOW_MS = 60 * 60_000;
/** How long a redeem's reply is kept for a retry with the same `request`. */
export const REDEEM_REPLAY_MS = 5 * 60_000;
/** A redeem's client nonce. */
export const REQUEST_ID = /^[A-Za-z0-9_-]{16,64}$/;

/** Crockford base32: no I, L, O or U, so a code read aloud or typed survives. */
const ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";

/** `groups` groups of four, e.g. `7Q4K-M2XD-9TPA` (3 groups: 60 bits). */
export function newCode(groups: number): string {
  const bytes = crypto.getRandomValues(new Uint8Array(groups * 4));
  const chars = [...bytes].map((b) => ALPHABET[b & 31]);
  const out: string[] = [];
  for (let i = 0; i < groups; i++) out.push(chars.slice(i * 4, i * 4 + 4).join(""));
  return out.join("-");
}

/** A typed or pasted code as it is hashed: upper case, no separators, O→0 and I/L→1. */
export function normalizeCode(code: string): string {
  return code.toUpperCase().replace(/[^0-9A-Z]/g, "").replace(/O/g, "0").replace(/[IL]/g, "1");
}

/**
 * How new devices sign in. `access`: Cloudflare Access (both vars, or
 * `DEV_AUTH=1` under `wrangler dev`). `setup`: neither var, setup codes.
 * `misconfigured`: exactly one var: sign-in fails closed.
 */
export type AuthMode = "access" | "setup" | "misconfigured";

export function authMode(env: { ACCESS_TEAM_DOMAIN?: string; ACCESS_AUD?: string; DEV_AUTH?: string }): AuthMode {
  if (env.DEV_AUTH === "1") return "access";
  const team = !!env.ACCESS_TEAM_DOMAIN?.trim(), aud = !!env.ACCESS_AUD?.trim();
  if (team && aud) return "access";
  return team || aud ? "misconfigured" : "setup";
}

export const MISCONFIGURED = "This server has only one of ACCESS_TEAM_DOMAIN and ACCESS_AUD set. Set both (Cloudflare Access) or neither (setup codes).";

/**
 * The key failed redeems are counted under: the address, an IPv6 address by
 * its /64 (one host usually holds the whole /64). No address: one shared key.
 */
export function addressKey(ip: string | null): string {
  if (!ip) return "local";
  ip = ip.trim().toLowerCase().slice(0, 64);
  const mapped = ip.match(/^::ffff:(\d+\.\d+\.\d+\.\d+)$/);
  if (mapped) return mapped[1];
  if (!ip.includes(":")) return ip;
  const [head, tail] = ip.split("::", 2);
  const groups = (part: string | undefined) => (part ? part.split(":") : []);
  let left = groups(head);
  if (tail !== undefined) {
    const right = groups(tail);
    const width = right.reduce((n, g) => n + (g.includes(".") ? 2 : 1), 0);
    left = [...left, ...Array(Math.max(0, 8 - left.length - width)).fill("0"), ...right];
  }
  const prefix = left.slice(0, 4).map((g) => (parseInt(g, 16) || 0).toString(16));
  return prefix.join(":") + "::/64";
}

const escape = (s: string) => s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

/** The root page: the setup code (unclaimed) or "This is a bit server". */
export function serverPage(origin: string, setupCode: string | null): Response {
  const html = (setupCode ? SERVER_SETUP_HTML.replace("{{SETUP_CODE}}", escape(setupCode)) : SERVER_HTML)
    .replaceAll("{{HOST}}", escape(origin));
  return new Response(html, {
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      // A setup code is shown once: never cached anywhere.
      "Cache-Control": "no-store",
      "X-Robots-Tag": "noindex, nofollow",
      "Referrer-Policy": "no-referrer",
      "Content-Security-Policy": "default-src 'none'; img-src 'self' data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    },
  });
}
