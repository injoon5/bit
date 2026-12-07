// bit.injoon5.com: static Astro site, English at / and Korean at /ko.
import { defineConfig } from "astro/config";
import tailwindcss from "@tailwindcss/vite";
import sitemap from "@astrojs/sitemap";

export default defineConfig({
  site: "https://bit.injoon5.com",
  output: "static",
  // /features is served from features.html; Cloudflare's assets drop the extension.
  trailingSlash: "never",
  build: { format: "file", assets: "_assets" },
  i18n: {
    locales: ["en", "ko"],
    defaultLocale: "en",
    routing: { prefixDefaultLocale: false },
  },
  integrations: [
    sitemap({
      // The 404 pages and the self-hosted server's own pages are not part of the site's index.
      filter: (page) => !/\/(404|server|server-setup)$/.test(page.replace(/\/$/, "")),
      i18n: { defaultLocale: "en", locales: { en: "en", ko: "ko" } },
    }),
  ],
  vite: { plugins: [tailwindcss()] },
});
