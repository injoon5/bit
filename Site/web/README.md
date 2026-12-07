# bit.injoon5.com

The bit website: Astro (static) with Tailwind CSS v4, built from the design in `../design` (the design record; don't edit it from here).
English is at `/`, Korean at `/ko`. It deploys as its own Cloudflare Worker with static assets (`wrangler.jsonc`).

| Command | What |
|---|---|
| `npm run build` | Builds `dist/`. |
| `npm run check` | The design's behaviour checks (demo, TOC, reveals, merge figure, reduced motion) against `dist/`. |
| `npm run render [filter]` | Renders every page at 1440 and 390, light and dark, into `renders/`, and diffs each with `../design/renders/` (`renders/report.txt`, `renders/diff/`). |
| `npm run record` | Records the merge figure to `renders/merge.webm`. |
| `npm run typecheck` | `astro check`. |

The tools serve `dist/` with `tools/serve.mjs`, which maps paths the way the Worker's assets do, and use Playwright from `Branding/node_modules`.

## Where things are

- `src/i18n/en.ts`, `ko.ts`: all copy (moved from the design's `src/*.mjs`). `ko.ts` is typed against `en.ts`.
- `src/content/changelog/<lang>/<version>.json`: release notes, a content collection (`src/content.config.ts`).
- `src/views/`: one component per page, taking `lang`; `src/pages/` and `src/pages/ko/` are one-line routes.
- `src/components/`: the components in `../design/components.md`. Behaviour is in each component's `<script>` (inlined by Astro; no framework).
- `src/styles/`: `tokens.css` is the design's Tailwind `@theme`; `site.css` is the design's stylesheet, in the components layer.
- `src/assets/shots/`: captures, served as AVIF and WebP through `astro:assets`. `public/`: fonts, OG images, icons.
- `/server` and `/server-setup`: the page a self-hosted server will show; self-contained, not wired into `Server/`.

Before launch, replace the placeholders listed in `../design/SPEC.md`.
