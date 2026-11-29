/**
 * Cloudflare Access in front of the sign-in route (PLAN §6).
 *
 * Access sits in front of `bit.ij5.dev/api/auth/*` (and later the web view),
 * with ij5.dev as its OpenID Connect login method. When a request gets
 * through, Access adds `Cf-Access-Jwt-Assertion`: an RS256 JWT signed by the
 * team's keys. The Worker checks it itself (defense in depth: a request that
 * reached the Worker some other way, e.g. a workers.dev URL, has no valid
 * assertion).
 *
 * Config: `ACCESS_TEAM_DOMAIN` (https://<team>.cloudflareaccess.com) and
 * `ACCESS_AUD` (the Access application's audience tag), both plain vars.
 */

export interface AccessIdentity {
  email: string;
  sub: string;
}

type JWK = JsonWebKey & { kid?: string };

let certCache: { url: string; keys: JWK[]; at: number } | null = null;

async function teamKeys(teamDomain: string): Promise<JWK[]> {
  const url = `${teamDomain.replace(/\/+$/, "")}/cdn-cgi/access/certs`;
  if (certCache && certCache.url === url && Date.now() - certCache.at < 10 * 60_000) return certCache.keys;
  const res = await fetch(url);
  if (!res.ok) throw new Error(`Access certs: ${res.status}`);
  const body = (await res.json()) as { keys: JWK[] };
  certCache = { url, keys: body.keys, at: Date.now() };
  return body.keys;
}

function b64url(s: string): Uint8Array {
  const pad = s.length % 4 === 0 ? "" : "=".repeat(4 - (s.length % 4));
  const bin = atob(s.replace(/-/g, "+").replace(/_/g, "/") + pad);
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

/** Verifies an Access JWT: RS256 signature by a team key, audience, issuer and expiry. */
export async function verifyAccessJWT(token: string, teamDomain: string, aud: string): Promise<AccessIdentity | null> {
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  let header: { alg?: string; kid?: string };
  let payload: { aud?: string | string[]; iss?: string; exp?: number; nbf?: number; email?: string; sub?: string };
  try {
    header = JSON.parse(new TextDecoder().decode(b64url(parts[0])));
    payload = JSON.parse(new TextDecoder().decode(b64url(parts[1])));
  } catch {
    return null;
  }
  if (header.alg !== "RS256") return null;
  const keys = await teamKeys(teamDomain);
  const jwk = keys.find((k) => k.kid === header.kid);
  if (!jwk) return null;
  const key = await crypto.subtle.importKey("jwk", jwk, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
  const ok = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, b64url(parts[2]),
    new TextEncoder().encode(`${parts[0]}.${parts[1]}`));
  if (!ok) return null;
  const now = Math.floor(Date.now() / 1000);
  const auds = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
  if (!auds.includes(aud)) return null;
  if (payload.iss !== teamDomain.replace(/\/+$/, "")) return null;
  if (!payload.exp || payload.exp < now - 30) return null;
  if (payload.nbf && payload.nbf > now + 30) return null;
  if (!payload.email || !payload.sub) return null;
  return { email: payload.email, sub: payload.sub };
}
