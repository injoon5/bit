import en from "./en";
import ko from "./ko";
import type { Copy } from "./en";

export type Lang = "en" | "ko";
export type { Copy };
export type PageKey = "home" | "features" | "download" | "selfhost" | "changelog" | "privacy" | "lost";

export const copy: Record<Lang, Copy> = { en, ko };
export const other = (lang: Lang): Lang => (lang === "en" ? "ko" : "en");

export const GH = "https://github.com/injoon5/bit";
export const DMG = GH + "/releases/latest/download/bit.dmg";
export const DEPLOY = "https://deploy.workers.cloudflare.com/?url=" + GH + "/tree/main/Server";
export const SITE = "https://bit.injoon5.com";

const paths: Record<Exclude<PageKey, "lost">, string> = {
  home: "", features: "features", download: "download", selfhost: "self-host", changelog: "changelog", privacy: "privacy",
};

/** The path of a page in a language: /features, /ko/features, /, /ko. The 404 page links to home. */
export function href(lang: Lang, key: PageKey, hash = ""): string {
  const p = key === "lost" ? "" : paths[key];
  const base = lang === "en" ? "/" + p : "/ko" + (p ? "/" + p : "");
  return base + (hash ? "#" + hash : "");
}

/** Section ids on the document pages. The mockups used s1, s2…; the built site uses words. */
export const sectionIds = {
  download: ["mac", "iphone", "source"],
  selfhost: ["deploy", "connect", "devices", "limits", "updating", "docker"],
  privacy: ["stored", "access", "connections", "delete", "website"],
} as const;

/** Dates on the changelog, written the way each language writes them. */
export const longDate = (lang: Lang, iso: string) =>
  new Intl.DateTimeFormat(lang === "en" ? "en-US" : "ko-KR", { year: "numeric", month: "long", day: "numeric", timeZone: "UTC" }).format(new Date(iso + "T00:00:00Z"));
