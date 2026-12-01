# bit — personal notes app plan (draft 1)

> Personal software for one person (you). Never a product. Installed from Xcode only.
> Draft 1 includes your answers. Where you didn't pick, I took my recommendation and marked it **(default)**. Change anything by saying so.
> Mockups: [Design/mac.html](research/archive/design-mockups/mac.html) · [Design/iphone-home.html](research/archive/design-mockups/iphone-home.html) · [components-mac](research/archive/design-mockups/components-mac.html) · [components-ios](research/archive/design-mockups/components-ios.html) (round 1 is in [Design/round1/](Design/round1/))
> **M0 is done.** Results, measurements and open checks: [research/m0/results.md](research/m0/results.md). Decisions made during M0 are in §15.
> **M1 is done** (local notes on Mac and iPhone): [research/m1/results.md](research/m1/results.md). Decisions M1-1…M1-25 are in §15b.
> **M3 is done** on branch `m3`: decisions M3-1…M3-19 in §15d, [results](research/m3/results.md).
> **M4 is built** on branch `m4` (collections, properties, share links): decisions M4-1…M4-18 in §15e, [results](research/m4/results.md). Server deployed. The M5 plan is in §20.
> **M9 is done** on branch `m9` (Nearby): decisions M9-1…M9-c9 in §15j, [results](research/m9/results.md). Server deployed.
> **M8 is done** on branch `m8` (the agent API): decisions M8-1…M8-25 in §15i, [results](research/m8/results.md). Server deployed.
> **M7 is done** on branch `m7` (Editor and links): decisions M7-1…M7-20 in §15h, [results](research/m7/results.md).
> **M6 is done** on branch `m6` (Collections 2): decisions M6-1…M6-18 in §15g, [results](research/m6/results.md).
> **M2 is built** (M1 follow-ups + sync): [research/m2/results.md](research/m2/results.md). Decisions M2-1…M2-31 are in §15c. Sync is deployed at bit.ij5.dev (§17). The M3 plan is in §18.

---

## 0. Principles

1. **Native.** UIKit on iPhone, AppKit on Mac. No Catalyst, no web views in the editor. **iOS / macOS 27 minimum** (the editor needs 27-only TextKit hooks; see [research](research/appkit-uikit.md)), Liquid Glass, follow the HIG.
   **No custom components unless really needed.** Use stock controls (NSOutlineView source list, NSMenu, NSPopover + NSTableView, UISearchController, sheets, UIContextMenu, swipe actions, UIListContentConfiguration…). Custom code is only for what the SDK doesn't have (likely: the inline table grid, link/date tokens inside text), and even those copy system styling.
2. **Text is text.** A page is one markdown string. No blocks.
3. **Invisible sync.** Things Cloud is the model. No spinners, no "last synced", no conflict dialogs. A delay of a couple of seconds is fine.
4. **Never lose a keystroke.** Paragraph-level 3-way merge. When that's impossible, the losing version goes into history.
5. **Data can leave.** One-click export to `.md` + front matter. Agents get a proper API instead of raw files.
6. **Small on purpose.** No plugins, templates, relations, widgets, Spotlight, Shortcuts or AI. AI stays out of the editor too. There's no global switch, so every text view sets `writingToolsBehavior = .none`, `inlinePredictionType = .no`, and grammar checking off (`grammarCheckingType = .no` on iOS 27, `isGrammarCheckingEnabled = false` on Mac). M0 finding: on the Mac, AppKit still injects a Writing Tools submenu into the **Edit menu** even with `.none`; `EditMenuCleaner` strips it by selector.

**Platforms, in order:** Mac + iPhone first → iPad later (the iPhone app in a split view, no special work until then).

---

## 1. Locked decisions

| # | Decision | Choice |
|---|---|---|
| D1 | Source of truth | SQLite (GRDB) + export. No live mirror folder (Q38: no) **(default)** |
| D2 | Sync backend | Custom op log on Cloudflare Worker + one Durable Object **(default)** |
| D3 | Body conflicts | **B** — paragraph-level 3-way merge, fall back to LWW + revision. It's about a day of work, so yes |
| D4 | Hierarchy | **A** — everything is a page; any page can have children **(default)** |
| D5 | Metadata | Structured properties in the DB, exported as front matter **(default)** |
| D6 | Links | **B** — `[[Title\|p:id]]` with fast `[[` completion (fuzzy, recents first, "Create page…" as the last row) |
| D7 | Syntax display | Live preview: markers show only around the cursor (Q9: yes) **(default)** |
| D8 | Tables | GFM pipe table + `{: …}` attribute line. Mac: a **stock NSTableView** as an inline attachment. iPhone: a read-only grid + an edit sheet. Typed columns + sort (Q30), no formulas. Not `NSTextTable` (it forces TextKit 1 and one paragraph per cell) |
| D9 | Database | Collections = page whose children share a schema. Views: **table, list, gallery** (Q32). No relations (Q33) **(default)** |
| D10 | Print | Typst embedded via Rust, A4 **(default)** |
| D11 | Shared core | Swift package for everything; Rust only for Typst **(default)** |
| D12 | Share mode | **Per page setting:** Off / Snapshot / Live (in the page's Aa popover) |
| D13 | Encryption | **A** — TLS only |
| D14 | Auth | **B + C** — see §6 |
| D15 | Nearby | Handoff + Network.framework P2P sync + presence signals (Q41) **(default)**; scheduled late |
| D16 | Build tool | XcodeGen (simple YAML, easy for me to edit headless) |
| D17 | Daily notes | One page per day; **editable** daily template (Q21); tasks with a date show up in that day's note (Q20 b) |
| D18 | Visual direction | **Mac: A · Quiet, with the stock glass sidebar (like Finder)** ([mac.html](research/archive/design-mockups/mac.html)). B's opaque flush sidebar was dropped after M0: on macOS 27 the stock sidebar is already flush and full height, and stock wins. **iPhone: A · Library + Recent cards** ([iphone-home.html](research/archive/design-mockups/iphone-home.html)). System accent. Page icons only in sidebar and lists |
| D19 | Aliases (Q23) | **No.** One parent per page |

> Mockups are **directions, not specs**. Where the SDK's native component behaves or looks a bit different, the native one wins, unless it breaks something important (then we discuss).

### Per-page settings (the "Aa" popover)
Stored as page properties and synced:
- **Font:** SF Pro or New York
- **Width:** Narrow / Standard / Wide (Notion-style, with no visible inner containers — Q13)
- **Share link:** Off / Snapshot / Live
- **Focus mode** is per window, not per page (it dims the chrome). The word count sits in the bottom corner (Q12)

### Title rule (Q14)
The first line of every page **is** its title and is always styled as H1. When stored, it is `# Title`. If you delete the `#`, the line still renders as the title and the `#` comes back on save. The sidebar, links and search use that line. Empty first line → "Untitled".

---

## 2. Data model

```
Page
  id            UUIDv7
  parentId      Page?            (nesting)
  sortKey       fractional index
  kind          note | daily | collection
  body          String           (first line = "# Title")
  title         derived from body, cached for lists/search
  icon          SF Symbol name | nil   (nil = default for the kind; Q27, Q-P)
  iconColor     system color name | nil (nil = sidebar tint; Q-P)
  props         [key: Value]     (typed: text, number, date, select, multi-select, checkbox, url)
  settings      { font: sf|ny, width: narrow|standard|wide, share: off|snapshot|live }
  pinned        Bool              (Q24)
  createdAt, updatedAt, trashedAt?      (trash, 30 days — Q26)
  clocks        [field: HLC]

Nesting (Q-Q): **pages only, no folders.** Every item is a page with its own body, and any page can have child pages (`parentId`). A page with an empty body works as a folder. One kind of thing, one default icon.

Collection schema: on the collection page → [{key, name, type, options}], views [{type: table|list|gallery, sort, filter, visibleProps}]
Link index (derived): sourceId, targetId, range, kind
Attachment: sha256, mime, size, state; originals kept forever; iPhone downloads on demand (Q40)
Revision: pageId, body, at, device, reason   (a safety net; a minimal "Restore" menu, no fancy UI — Q36)
```

**Daily notes:** a daily page's id is derived from its date (`daily-2026-11-29` → UUIDv5). Two offline devices creating "today" produce the *same* page, so there are no duplicates and nothing to merge.

**On Q23 (aliases), since you asked:** an alias would let a single page appear under two parents at once, like a Mac alias or symlink. Example: "Japan budget" shown under both *도쿄 여행* and *Finances*, still one page. Notion doesn't have it either. **Recommendation: no.** One parent per page; link from the other place instead.

---

## 3. bit markdown dialect

CommonMark + GFM, plus:

| Thing | Syntax | Notes |
|---|---|---|
| Page link | `[[Title\|p:id]]` | editor shows only "Title" as a link; completion on `[[` |
| Embed | `![[Title\|p:id]]` | read-only inline preview |
| Date | `@2026-11-29` (typed as `@today`, `@fri`, `@dec 3`) | becomes a chip; links to that day's note |
| Tag | `#tag` | searchable only, not in the sidebar (Q25) |
| Task | `- [ ] text @date` | dated tasks appear in that day's note under "Due today" (read-only mirror, tick-able) |
| Callout | `> [!note] Title` | |
| Highlight | `==text==` | |
| Math | `$…$`, `$$…$$` (Q22) | rendered on screen by the embedded Typst (M3-15); Typst for print; KaTeX on share pages |
| Image / file | `![name](blob:<sha>)` on its own line | consecutive lines = a gallery; PDFs are chips (M3-16) |
| Table attrs | `{: widths=2,1,1 align=l,c,r sort=2d}` on the line after a table | |
| Collection view | ` ```bit-view collection=p:… view=gallery ``` ` | |
| Footnote | `[^1]` | |

**Lines are paragraphs (M0 decision).** The editor treats every line as its own paragraph, so a single Return starts a new paragraph, as in Bear or Notion. The stored markdown is exactly what was typed. The HTML and Typst renderers follow the editor, not CommonMark: a single newline is a paragraph break. That way print, share pages and the editor agree. `.md` export keeps the text as is.

Images resize inline. Galleries = consecutive images. PDFs show as file chips that open Quick Look (Q16). Headings fold (Q18). A minimal outline appears only on long pages, as a quiet button in the toolbar (Q19).

**Formatting bar on iPhone (Q10):** only things that are hard to type on a phone keyboard: `[[` link · `@` date · task · indent / outdent · table · image · math · undo. ⌘B / ⌘I / ⌘K insert markdown on both platforms. Slash commands (`/table`, `/date`, `/math`) too (Q11).

---

## 4. Sync engine

Same design as draft 0, now final:
- Every change is written to the local DB **and** to an `outbox` table in the same SQLite transaction. The UI never waits.
- An op is `{opId, entity, id, fields, hlc}`; HLC is a hybrid logical clock. Per-field last-write-wins, like Things Cloud's per-property history.
- **Body merge (D3 B):** each device stores `syncedBody` (the last body both sides agreed on). When a remote body arrives and the local body has unsent edits: run a 3-way merge per paragraph (base = `syncedBody`). If both sides changed the *same* paragraph, the newest HLC wins and the other version is saved as a `Revision`.
- The Durable Object "Vault" assigns `seq`, appends to its SQLite log, broadcasts over WebSockets (hibernation API) and keeps a snapshot for new devices. It never merges.
- Foreground: WebSocket (`?since=lastSeq`; the server sends the backlog first). New device or one past the compaction floor: `GET /api/snapshot` first. Background iPhone: no APNs (no paid program, M2-13): the outbox is flushed in a background task when the app leaves, and background app refresh catches up when iOS allows.
- **As built in M2** (§15c): per-field LWW against `page.clocks`; a remote value that wins is stripped from our unsent outbox rows (M2-16). `syncedBody` = the last body the server is known to have (set on our body op's ack and when a remote body is applied); a remote body that arrives while ours is unacknowledged is merged with `syncedBody` as base (daily notes and the template: the template as base). Pure insertions at the same spot keep both (M2-12). The merging device keeps the loser as a revision; the merged body is a new local op. A tombstone is final; an unsent local edit to a deleted page survives as a new page; a newer full create (a daily note opened again) brings an id back (M2-15). Applying remote ops never creates outbox ops (except a merge result).
- Attachments: content-addressed by SHA-256 → R2.
- **P2P (late milestone):** the same op protocol over Network.framework + Bonjour peer-to-peer (AWDL), so Mac and iPhone sync with no internet. **Signals** ride the same channel: e.g. "Mac is near" shows a chip on the iPhone to continue there, and a quick capture on the phone appears on the Mac instantly.

---

## 5. Server (Cloudflare)

Domain: **`bit.ij5.dev`** (default; tell me if you'd rather use injoon5.com)
- `bit.ij5.dev/api/*` — sync API + WebSocket (Worker → Durable Object)
- `bit.ij5.dev/s/<slug>` — share pages (public, `noindex`)
- `bit.ij5.dev/` — **read-only web view** of all your pages, behind Cloudflare Access (Q59)

**API (M3 additions, not deployed yet):** `PUT/GET/HEAD /api/blobs/<sha256>` (R2, hash checked), a `revision` entity, `printTemplate` on pages, `/api/health` → `features`.
**API (M2):** `GET /api/health`; `GET /api/auth/device?name=&redirect=bit://auth` (behind Access; mints a device token); with `Authorization: Bearer <token>`: `GET /api/sync?since=` (WebSocket: `push`/`ack` from the client, `ack`/`ops`/`reset` from the server), `GET /api/ops?since=`, `GET /api/snapshot`, `GET /api/devices`, `DELETE /api/devices/<id>`. The Vault DO keeps `ops`, `entities` (snapshot), `devices` (token hashes, acked seq) and the compaction floor.

**Rendering:** apps render HTML **on device** with the same renderer used for export, then upload it together with the ops. The Worker only serves stored HTML; it never parses markdown. This one decision powers share pages (snapshot or live) and the read-only web view.

---

## 6. Auth (D14: B + C)

- **Cloudflare Access** guards `bit.ij5.dev`. The identity provider is **your own OAuth service at ij5.dev**, added to Access as a generic OIDC provider (it works the same way GitHub login would). The policy allows only your account.
  → Need from you: the ij5.dev issuer URL, a client id + secret for Access, and whether it speaks OIDC (`/.well-known/openid-configuration`) or plain OAuth 2.
- **First device:** the app opens `ASWebAuthenticationSession` → Access login via ij5.dev → `/api/auth/device` (the Worker checks the `Cf-Access-Jwt-Assertion`) → mints a long-lived **device token** → redirects to `bit://auth?token=…` → stored in the Keychain.
  As built (M2-10): Access covers only `bit.ij5.dev/api/auth/*` (and later `/`, the web view); every other API route checks the device token instead, since an app can't carry an Access session. ij5.dev is an OIDC provider with one client, Access, so bit never holds a client secret. The Worker needs only `ACCESS_TEAM_DOMAIN` and `ACCESS_AUD` (plain vars).
- **More devices:** sign in the same way, **or** pair by QR code from a signed-in device (B). The QR carries a one-time code that the Worker exchanges for a new device token.
- **Agents / scripts:** ~~Access service tokens (C)~~ → **agent tokens** minted in Settings ▸ Agents (read only or read and write), as built in M8 (M8-3).
- Revoke any device from Settings → Devices.

---

## 7. Agent access (Q6, Q38)

- **Local (Mac):** the Mac app ships a small `bit` CLI and an **MCP server** that talk to the running app over a Unix socket. If the app isn't running, they open the SQLite DB directly (WAL mode makes this safe). Tools: `search`, `read_page`, `list_tree`, `create_page`, `update_page`, `append_daily`, `export`.
  Writes go through the normal store → outbox, so agent edits sync like your own.
- **Remote:** the same tools over HTTPS on the Worker, using an Access service token.
- Migration from Obsidian is not built in. An agent can do it later through this API.

---

## 8. Editor

**Subclass `NSTextView` / `UITextView` on TextKit 2. No custom text view** (STTextView-style). That would lose IME, accessibility, undo and selection behavior, which the Korean requirement depends on, and Apple's TextKit engineers recommend subclassing. 27-only hooks give viewport-layout control and keep inline views alive.
- An incremental parser in BitKit produces attribute runs and hidden-marker ranges.
- **Link tokens and date chips are styled text** (attributes + custom fragment drawing), **not** attachment views. Attachment views only for tables, math, images, embeds and collection views.
- Guardrails: never touch `layoutManager` or `NSTextTable` (either silently and permanently drops the view to TextKit 1). A debug assertion catches the fallback. Never restyle while Korean IME marked text is active.
- ~~Known risks for the M0 spike~~ → measured in M0 ([results](research/m0/results.md)):
  - **Estimated height is a real problem**: hundreds of height changes, jumps up to 15k pt, and the scroller knob runs backwards on a 20k-word note. **Fix (decided):** lay out the whole document after open, in idle chunks. That costs 115–120 ms for 20k words and makes the height exact, with no jitter.
  - Tap-to-caret: exact at 50/90/99% depth on both platforms. No FB15241823 symptom.
  - Typing 90% into 20k words: 3 ms per keystroke (budget 8.3 ms). The incremental parse takes 0.2 ms.
- **Live preview, as built in M0:**
  - Inline markers (`**`, `` ` ``, `[[`, `]]`, `@`) are hidden with a 0.01 pt clear font, so they have zero width. `|p:id` is always hidden.
  - List and quote markers (`- `, `- [ ] `, `> `, `1. `) keep a fixed-width slot and only change color, so nothing reflows when they show. The bullet, checkbox and quote bar are drawn by `BitLayoutFragment` in the marker's place, and hidden while the marker is revealed.
  - On the Mac, heading markers (`## `) collapse like inline markers; when revealed, `BitLayoutFragment` draws them hanging in a 44 pt margin left of the column. The text container is exactly the column, so selection highlights line up with the text.
  - On iPhone there is no room for a margin, so heading markers sit inline and collapse.
  - Markers reveal per span when the **caret** touches the span (both ends inclusive), and only while the view is first responder. A range selection never reveals markers, so a selected page stays rendered.
  - Selection paints a background only (`selectedTextAttributes` without a foreground color); otherwise hidden markers show through in the selection color.
  - Typing attributes never come from a hidden marker, so Korean marked text is always visible.
- Date chips show the ISO date as typed (`2026-11-29`), always (Q-N). No friendly labels: what you see is what is stored.
- **Completion (`[[`, `@`, `/`)** is one of the few justified custom pieces; neither framework has an app-driven inline completion UI. Mac: a child panel with a stock NSTableView. iPhone: suggestions replace the formatting bar (a strip of standard items). As built in M1: fuzzy with 초성, recently opened first, "Create page “…”" last; `@` understands English and Korean day words and always writes ISO. Slash commands move to M3.
- **As built in M1** (M1-16…M1-18): the whole document is laid out in idle slices after open; a jump past that finishes it first. A tap or click right after a bold word or a link lands outside the formatting. With no text, the caret takes the title's font.

**Fonts (Q46):** SF Pro or New York per page. Code: SF Mono.
- SF Pro → Korean in **Apple SD Gothic Neo** (system cascade).
- New York → Korean in **Nanum Myeongjo**, bundled in the app (OFL license, so OK to embed; Regular / Bold / ExtraBold). It is wired in through a custom font cascade list (`kCTFontCascadeListAttribute`), so the text system picks it per glyph.
- **Matching:** New York has many weights while Nanum Myeongjo has three, so weights are mapped (≤500 → Regular, 600–700 → Bold, 800+ → ExtraBold).
  - Hangul is scaled **0.93**, the same Hangul-to-cap-height ratio as Apple's SF + SD Gothic Neo.
  - M0 finding: Core Text honors a cascade entry's matrix *scale* but ignores its size and translation, so there is **no baseline nudge**. Fixed per-block line heights keep mixed lines from jumping instead.
  - Hangul has no italics, so italic text gets a synthetic oblique on the Hangul cascade entry, for both fonts. The same pairing is used in Typst print and on share pages (web font), so a page looks the same everywhere.
- Daily note titles use the **system language** by default (e.g. "Saturday, November 29" / "11월 29일 토요일"), with a Settings override (System / English / 한국어 / custom format).

**Tables:** the text storage keeps the pipe-table markdown.
- **Mac:** a stock `NSTableView` in an attachment. Column resize, header sorting and Tab between cells come free; it's styled quiet (hairlines, no outer box).
- **iPhone:** a read-only grid; tapping a cell opens an edit sheet.
- **M3 spike:** check whether iOS 27's now-public `NSTextTable` works under TextKit 2. If it does, revisit.

---

## 9. Print (Q43)

**As built in M3** (M3-12…M3-14, M3-19): templates Simple (Pretendard / New York), Report, Speech, Letter, Handout, in `Packages/BitKit/Sources/BitKit/Resources/Print/*.typ` over a shared `common.typ`. Previews: [research/m3/print](research/m3/print). Fonts: `Packages/BitTextKit/Sources/BitTextKit/Resources/Fonts/README.md`.

Typst, A4, themes first: **Essay** and **Report**. Content only (Q44).
- M0: typst 0.15.1 behind a small C ABI (`Packages/TypstKit/rust`), built into an xcframework for macOS, iOS and the iOS Simulator by `build-xcframework.sh` (not committed; about 3 minutes clean).
- `TypstRenderer` (BitKit) walks the editor's own parse, so screen and paper agree.
- System New York, SF and SD Gothic Neo are read from the OS on both platforms, plus the bundled Nanum.
- Speed: 35–140 ms per note.
- Cost: about 55 MB of binary per app. Trim in M3.
→ **I need your examples:** the project folder has none yet. Drop them into `research/archive/design-mockups/print-examples/` (PDFs or photos are fine).

---

## 10. Design

- Follow the system appearance (Q45). Embrace Liquid Glass in the chrome; keep the editor surface flat and quiet (Q49).
- "A little whimsy, Apple-style" (Q48): spring physics on checkboxes and disclosure, a satisfying task tick, a soft "today" transition. Nothing bouncy in the editor.
- iPhone: standard toolbar buttons, no Magic Plus (Q47). Share extension only (Q54).
- Mac: no global hotkey or menu bar extra (Q53). Full menus and shortcuts, ⌘K quick open, multiple windows, window restoration.
- Mac sidebar: macOS 27 sidebars are already edge to edge and full height (Tahoe's floating inset is gone). Use the stock `.sidebar` split item with its system glass, as Finder does. No opaque fill, no private defaults.
- iPhone: the toolbar search field also works as quick open. Scene-based lifecycle (required by the iOS 27 SDK).
- References: Notion (calm), Linear (precision), Craft typography without the whimsy (Q51).

---

## 11. Repo layout

```
bit/
  PLAN.md
  project.yml                     XcodeGen
  Packages/
    BitKit/                       Model, Store (GRDB), Markdown, Styling, Sync, Render (HTML/Typst), Export
    BitTextKit/                   TextKit 2 glue shared by both editors
    TypstKit/                     Rust crate + script → xcframework
  Apps/
    Mac/                          AppKit app + bit CLI + MCP server
    iOS/                          UIKit app + share extension
  Server/                         Worker + Durable Object (TypeScript, wrangler)
  Design/                         mockups, previews, print-examples, Typst themes
```

As built in M0: `Packages/{BitKit, BitTextKit, TypstKit}`, `Apps/{Mac, iOS, Shared}` (Shared = code compiled into both apps), `Server/`, `research/m0/` (results, screenshots, sample PDFs). BitKit has an executable `bit-sync-probe` for the server spike.

Concurrency: BitKit uses Swift 6 with no default isolation and `Sendable` struct records (GRDB 7). The app targets use MainActor default isolation, and `@concurrent` for real background work (parsing big docs, sync, export).

Git: one `main` branch plus a short-lived branch per milestone (Q61). Tests only for the parser, the merge and the sync (Q62).

---

## 12. Milestones

| # | Goal |
|---|---|
| P | **Prototypes (now).** HTML mockups → you pick → I make a second round of variants of your picks |
| M0 ✓ | Spikes: TextKit 2 live-preview editor (Korean IME next to hidden markers, 20k-word scroll stability, tap-to-caret accuracy, TextKit 1 fallback guard), Typst → PDF on iOS, DO WebSocket echo. **Done**: [results](research/m0/results.md) |
| M1 ✓ | Mac + iPhone, local only: store, tree, daily notes, links + completion, backlinks, search, per-page settings, export. **Done**: [results](research/m1/results.md), follow-ups in §16 |
| M2 ✓ | Sync: outbox → Vault DO over WebSocket, per-field LWW + 3-way body merge, tombstones, snapshot + compaction, Access + device tokens, Settings ▸ Devices, Revert To; M1 follow-ups. No APNs (free account). **Deployed** at bit.ij5.dev: [results](research/m2/results.md) |
| M3 | Tables, slash commands, print templates, math, images + R2 attachments, synced revisions, Korean writing. Built on branch `m3`: [results](research/m3/results.md), decisions in §15d |
| M4 | Collections (table / list / gallery), properties, share links (no web view: your call). Built on branch `m4`: [results](research/m4/results.md), decisions in §15e |
| M5 | The daily driver: journal stream, Tasks, recurrence, calendar views, property registry and order, unlinked mentions, iPhone pages as one screen, UX pass. Built on branch `m5`: [results](research/m5/results.md), decisions in §15f; then an untangle pass, branding and a design pass |
| M6 ✓ | Collections 2 (§21): named views, group by, richer filters, row templates, page-link property, tags, front matter import, saved searches, editable iPhone embeds. Built on branch `m6`: [results](research/m6/results.md), decisions in §15g. Deployed |
| M7 ✓ | Editor and links (§21): heading links, link previews, image width and captions, gallery reorder, Mac split view, revision diff, share previews, iPhone polish. Built on branch `m7`: [results](research/m7/results.md), decisions in §15h. Deployed |
| M8 ✓ | Agent API (§7, §20, §21): `bit` CLI and MCP on the Mac, the same tools remotely (`/api/agent`, `/mcp`) with agent tokens, bulk import for Obsidian/Notion, a GitHub-style revision diff. Built on branch `m8`: [results](research/m8/results.md), decisions in §15i. Deployed |
| M9 ✓ | Nearby (D15): peer-to-peer sync over Bonjour/AWDL with a vault key, Open on <Device>, Handoff; sync made convergent under a 2,000-seed fuzz (lineage merge bases, delete as a floor). Built on branch `m9`: [results](research/m9/results.md), decisions in §15j. Deployed |
| P2 ✓ | Polish after M9 on branch `perf`: performance, rendering (A to H on both apps), platform parity, sync soak, the owner's asks, the design review. Decisions in §15k |
| M10 | iPad (proposed): the Library as a split view, `buildMenu` shortcuts, drag and drop between windows, scenes per window |

---

## 13. Round 2 answers

| Q | Answer |
|---|---|
| Q-A iPhone home | A · Library + Recent cards under Pinned. Settings: "Open to: Library / Today" |
| Q-B Mac | A · Quiet + stock glass sidebar (changed after M0, see M0-9) |
| Q-C Accent | System accent color |
| Q-D Page icon | Sidebar and lists only |
| Q-H Daily title | System language, overridable in Settings |
| Q-J Quick notes | Go into **today's daily note**. A top-level Inbox is one setting away (I read "sure" as no strong preference) |
| Q-K Korean serif | Nanum Myeongjo, bundled and tuned to match New York |
| Q-L Domain | `bit.ij5.dev` |
| D14 | ij5.dev OAuth as the Access identity provider |

Still open: Q-F (sidebar selection style), Q-G (backlinks collapsed?), Q-M (print examples). Q-E: grid (M4). Q-I: Monday by default, a setting (M4-26). The component mockups suggest defaults for E–G.

## 14. Open questions (round 2, archived)

- **Q-A.** iPhone home: A Library / B Today first / C Tabs / D Home / E Journal stream, or a mix? (I recommend **A**, plus an "Open to Today" setting borrowed from B.)
- **Q-B.** Mac direction: A Quiet / B Precise / C Paper, or a mix (e.g. A's chrome + B's sidebar density)?
- **Q-C.** Accent color: system blue, or a bit-specific one (indigo, terracotta, ink-black)?
- **Q-D.** Page icon: big above the title (Notion, mockup A/C), or only in the sidebar and lists (mockup B)?
- **Q-E.** Properties: one quiet line (A/C), or a labeled grid (B)? Hidden when empty?
- **Q-F.** Sidebar selection: gray (A), tinted (B/C), or full accent with white text (stock macOS)?
- **Q-G.** Backlinks at the bottom (decided). Collapsed by default, or always open?
- **Q-H.** Daily note title format: "Saturday, November 29" or "2026-11-29 (Sat)", Korean ("11월 29일 토요일"), or follow the system locale?
- **Q-I.** Week starts on Monday or Sunday?
- **Q-J.** Do untitled quick notes go to a top-level "Inbox" page, or into today's daily note?
- **Q-K.** Korean in New York pages: serif (AppleMyungjo) or sans (Apple SD Gothic Neo)?
- **Q-L.** Domain: `bit.ij5.dev` OK?
- **Q-M.** Print examples → `research/archive/design-mockups/print-examples/`.

---

## 15. Decisions made during M0

| # | Decision | Why |
|---|---|---|
| M0-1 | Each markdown line is a paragraph, in the editor and in the HTML/Typst renderers | One Return = one paragraph, like Bear/Notion; print and screen agree |
| M0-2 | Hide inline markers with a 0.01 pt clear font; give block markers fixed-width slots | Storage stays exact markdown (caret, undo, IME map 1:1); nothing reflows when block markers show |
| M0-3 | Reveal markers only while editing, and only around a caret, never for a range selection | Read-only glance stays clean; a selection stays rendered instead of turning into raw markdown (changed after M0 review) |
| M0-4 | Lay out the whole document after open (idle chunks) | TextKit 2's estimated height makes the scroller jump; 20k words cost about 120 ms once |
| M0-5 | Hangul scale 0.93, no baseline nudge, fixed line heights | Core Text cascade honors scale only |
| M0-6 | Synthetic oblique for Hangul italics | Otherwise `*강조*` is invisible |
| M0-7 | iPhone heading markers inline (collapse), Mac ones hang | No margin on a phone |
| M0-8 | Strip Writing Tools from the Mac Edit menu | `.none` doesn't remove it there |
| M0-9 | Mac sidebar: stock `.sidebar` item and source-list outline view on the system glass, like Finder; page icons are SF Symbols (Q-P) | User decision after M0: stock wins. The opaque fill (research option A) hid the glass with hard-coded colors that ignored Increase Contrast and Reduce Transparency |
| M0-10 | "Aa" is a stock menu toolbar item (Mac) / pull-down `UIMenu` (iPhone) in M0 | Popover/sheet (as designed) comes in M1 with the real settings |
| M0-11 | Window title + subtitle instead of the mockup's toolbar breadcrumb | Stock unified toolbar title; looks native on 27 |
| M0-12 | Op log protocol: `push`/`ack`/`ops`, `seq` assigned by the DO, dedupe by `opId`, HLC as a sortable string `wallMs-counter-node` | Simple, idempotent; LWW compares strings anywhere |
| M0-13 | Bundle id `dev.ij5.bit` on both platforms | Same app for Handoff later |
| M0-15 | Every page opens, including pages with children; its children nest under it in the sidebar (disclosure triangle on the Mac, outline disclosure with `.cell` style on iPhone, like folders in Notes: a tap on the row opens, only the chevron expands). Window subtitle shows the ancestor path | User request after M0. Matches the data model: nesting is `parentId`, not folders |
| M0-16 | iPhone Library's Today row follows the design ("today2"): a stock subtitle list cell (Today + the date), a tasks-left ring and count as a trailing accessory, and a chevron. No icon, no Journal row; Journal opens from the bottom-bar calendar button (M1) | The M0 stub showed plain rows. The ring is a small custom view because UIKit has no circular progress control; the count is a stub until the "Due today" mirror (M1) |
| M0-17 | Mac text container = the column; heading markers hang outside it, drawn by the layout fragment | Selections used to span both 44 pt margins and looked lopsided. Cost: the caret steps through the collapsed `## ` (M1: arrow keys skip collapsed markers) |
| M0-14 | iOS "go to top" uses `setContentOffset`, not `scrollRangeToVisible` | The latter doesn't scroll back to the start on a TextKit 2 `UITextView` (27.3) |

**Answers after M0**

| Q | Answer |
|---|---|
| Q-N Date chips | **ISO dates** as typed (`2026-11-29`). The chip is styled text only; no display text that differs from storage |
| Q-O Signing | Real devices soon. Team ID goes in `Config/Local.xcconfig` (gitignored, read by `Config/Signing.xcconfig`); no team id in the repo |
| Q-Q Folders vs nested pages | **Pages only.** No folder kind; any page can contain pages, and an empty page works as a folder (see §2, M0-15) |
| Q-P Page icons | **SF Symbols only**: no emoji, no custom icon art (icons are hard to do well). Built-in pages keep fixed symbols: daily notes `calendar`, Today `sun.max`. Pages (`doc.text`, with or without children: there are no folders) and collections (`square.grid.2x2`) get a default. What you customize is mainly **color**: each page can take a system color (`.systemRed` … `.systemGray`, or the default tint), plus optionally a different symbol from a curated list. One small picker covers both, because neither SDK has a symbol picker: an `NSPopover` on the Mac, a sheet on iPhone, each with a stock color row and a stock collection-view grid. System colors keep light/dark and Increase Contrast for free |

## 15b. Decisions made during M1

| # | Decision | Why |
|---|---|---|
| M1-1 | `Store` is an actor: async writes, synchronous reads (WAL readers never wait). The HLC ticks *inside* the write transaction and is persisted in `meta` | HLC order = commit order; a restart or a clock that steps back never reorders our own edits |
| M1-2 | Outbox ops for a page coalesce into its newest *unsent* op; `sentAt` marks in-flight rows, which are never touched again. A hard delete is a `deleted: true` tombstone op | Typing doesn't pile up ops; M2 can resend in-flight ops safely (the server dedupes by opId) |
| M1-3 | **⌘K inserts a link; ⌘O is Open Quickly** (your call) | ⌘K is the text convention on Mac and iPhone hardware keyboards |
| M1-4 | FTS5 trigram as external content on the page's rowid; terms under 3 characters use `LIKE` | Trigram can't index 2-syllable Korean words. Never VACUUM without `INSERT INTO page_fts(page_fts) VALUES('rebuild')` |
| M1-5 | The stored body always starts with `# ` (Q14), but the open editor's text is never rewritten while you type; the `#` shows on the next open | Rewriting under the caret fought the user |
| M1-6 | Aa popover/sheet: font, width, focus mode, counts. **No share link until M4** | Sharing needs the server |
| M1-7 | "Due today" and backlinks are a footer *after* the text, not inside it | Keeps storage == markdown. The daily-note design drew the box near the top, inside the text |
| M1-8 | Changes made elsewhere are merged into the open editor per paragraph (`ParagraphMerge`, base = last saved body); the open editor wins a conflict and the loser becomes a `Revision` | Never lose a keystroke with two windows; M2 reuses the same path for remote edits |
| M1-9 | Revisions: before an edit when the newest is over 30 min old, on merge conflicts, and before a restore | A cheap safety net (Q36); no UI yet |
| M1-10 | Trash moves a whole subtree with one `trashedAt`; Restore brings back exactly that subtree (to the top level if its parent is still trashed); purge after 30 days at launch | Q26 |
| M1-11 | **Mac page has no fill of its own**: the window background shows, so the toolbar matches the page at rest; a zero-height top split-item accessory asks for the soft scroll edge effect (progressive blur once text scrolls under the toolbar) | macOS 27 draws a hard band over opaque content under the toolbar; Finder looks seamless the same way |
| M1-12 | Mac toolbar: back/forward are navigational (before the title, like Finder) and only shown with history; day ‹ Today › on daily notes; Aa. **Search lives at the top of the sidebar** (stock `NSSearchField` in a top accessory, like System Settings) and opens the Open Quickly panel over itself | Your requests; AppKit 27 has no sidebar search API |
| M1-13 | Sidebar footer "New Page": a stock bottom accessory with the soft edge, its `+` on the outline's icon column, measured from the outline's real geometry (reported after layout, never during it) | Your alignment notes; changing constraints during layout recursed until AppKit trapped |
| M1-14 | iPhone formatting bar: a horizontally scrolling row of stock glass buttons | `UIToolbar` folded items into a "…" menu. Rework pending (§16 follow-ups) |
| M1-15 | iPhone back buttons are a chevron only (`.minimal`); titles stay in the long-press menu | Your call; also removes the duplicated title pill during pushes |
| M1-16 | A tap/click right after a bold word or link lands *after* the hidden closing marker; links and dates open only on their glyphs; the checkbox hit area is the drawn box | Found by typing Korean by hand on the phone |
| M1-17 | Mac editor lives in a container document view (text + footer) with its own `scrollRangeToVisible` (TextKit 2 segment rects + `scrollToVisible`); iPhone "go to top" is `setContentOffset` for every caller | TextKit 2 only scrolls to a range when the text view is the document view; M0-14 |
| M1-18 | Idle full layout waits for the first frame, runs ≤6 ms slices, refreshes the viewport when done; a jump past it finishes it first | Exact height (0 changes while scrolling) without a slower first frame; jumps never land on estimates |
| M1-19 | Daily template is a page (`kind: template`, deterministic id), edited from Go ▸ Edit Daily Template (Mac) or Library ⋯ (iPhone). Mac sidebar Journal shows the last 30 days; iPhone uses a short calendar sheet | D17 with no extra UI |
| M1-20 | Markdown export: YAML front matter, page links → relative `.md` links, one folder per page tree, `Journal/`, zipped with `NSFileCoordinator` `.forUploading` | Portable in any editor; no zip code of our own |
| M1-21 | Mac windows restore their page (`NSWindowRestoration`) and support tabs; iPhone restores the top page (`NSUserActivity`) | WWDC26 289 |
| M1-22 | Links to pages that don't exist do nothing | A click used to open a blank editor |
| M1-23 | iPhone sets `CADisableMinimumFrameDurationOnPhone` | Our own display links were capped at 60 Hz on ProMotion |
| M1-24 | Real-input testing: `-BitInputSource` sets this editor's input source; HID `CGEvent`s + AX for caret placement and read-back; `-BitDatabase`/`-BitSeed` keep tests off your notes | 2-Set typing tested for real without touching the system input source |
| M1-25 | Page icon picker: a stock color row (default tint + 13 system colors) and a 56-symbol curated grid; Mac popover from the row's context menu, iPhone sheet | Q-P |

## 15c. Decisions made during M2

| # | Decision | Why |
|---|---|---|
| M2-1 | Mac popovers are sized by Auto Layout (content pinned at 20 pt margins, popover takes the fitting size); Aa is a macOS form: trailing labels, one control column, each font segment drawn in its font | M1's Aa and icon popovers were clipped |
| M2-2 | **Open Quickly opens centered over the window**; the sidebar search field is only a button (your call). Spotlight's shape: one `NSGlassEffectView` slab, 22 pt query line, accent-colored selection; the panel is clipped to the glass | Your notes; the square backing showed at the corners |
| M2-3 | Completion: menu material and metrics (24 pt single-line rows, accent highlight). Anchored on the trigger's TextKit 2 segment rect; never covers the line; flips above when there's no room in the *visible text area*; stays inside it; follows scroll, growth, moves and resizes; hides while the trigger is off screen | Your note: it covered the typed text (`firstRect` landed on the line) |
| M2-4 | Icon picker condensed: two swatch rows, 28 pt symbol circles filling with the color (Reminders) | Your note: smaller |
| M2-5 | Trash = Recently Deleted: inset table, where it was + when, days left, empty state, actions enabled by selection, ↩ restores | macOS 27 conventions |
| M2-6 | Screenshots via ScreenCaptureKit filtered to bit's windows (`tools/shot.swift`); never a screen-rect capture while other apps are up | A rect capture caught other apps' windows |
| M2-7 | iPhone keyboard bar = Link · Task · Bold · Indent (hold for Outdent) · Hide. It is a view of the page pinned to `keyboardLayoutGuide`, not an `inputAccessoryView`; the text scrolls under it with the stock soft edge | Your picks; any accessory view sits on the keyboard's opaque host and clips the text |
| M2-8 | No caret-visibility check while Korean is composing | −0.5 ms per composition step; Latin was already at M0's level side by side |
| M2-9 | Revert To: File menu (Mac), ⋯ menu (iPhone); save first, restore through the normal merge path; the replaced text is kept as "Before reverting" | Q36, minimal; a revert can be reverted |
| M2-10 | Access covers only `/api/auth/*`; the Worker verifies the Access JWT itself and mints device tokens (stored hashed in the Vault, handed only to `bit://auth`); every other route takes `Authorization: Bearer` | An app can't hold an Access session; defense in depth |
| M2-11 | The server validates ops (field whitelist, HLC format, size) and acks a bad op with an error (the client drops it); snapshot = per-field LWW; hourly compaction behind the lowest acked seq of devices seen in 90 days; `reset` below the floor | PLAN §17; a bad op must not loop forever |
| M2-12 | Paragraph merge: lines both sides only *added* at the same spot are all kept, the older side's first | Two devices appending to today's note conflicted; HLC order makes both devices agree |
| M2-13 | No APNs (free account): foreground WebSocket, flush on background (background task), BGAppRefresh catch-up | Decision 1 |
| M2-14 | Device token in the Keychain; a scratch store (`-BitDatabase`) keeps its own in `meta`; `-BitServer`, `-BitDevSignIn`, `-BitSyncLog` for testing | Tests never touch your sign-in |
| M2-15 | Tombstones are final; an unsent local edit to a deleted page survives as a new page; a newer full create (daily note) brings the id back | Never lose a keystroke without resurrecting half pages |
| M2-16 | A remote field that wins is stripped from our unsent outbox rows | Coalescing would otherwise resend our older value with a newer HLC |
| M2-17 | The device that merges keeps the losing version as a revision (revisions don't sync) | Simple; see Risks (M3 may sync revisions) |
| M2-18 | Mac: an edit while bit is inactive saves immediately; a user-initiated activity is held while the outbox has unsent rows | App Nap delayed saves and sends by tens of seconds |
| M2-19 | Each engine start is a generation; a stale loop never touches state; network/wake only cut the backoff (`reconnectNow`) | Found end to end: two loops, nothing sent |
| M2-20 | Sends wait ~0.8 s after local writes settle | Typing doesn't become one op per save; ~1–1.2 s end to end is within §0.3 |
| M2-21 | `bit-sync-probe` (M0) removed | The engine tests and the end-to-end run replace it |
| M2-22 | Settings is a SwiftUI form: bit ▸ Settings… (⌘,) on the Mac, Library ⋯ ▸ Settings on iPhone: Sync (sign in/out) and Devices (remove) | The plan allows SwiftUI for Settings |
| M2-23 | iPhone Journal: a small custom month grid (44 pt rows, a dot under days with a note, today in the accent color, swipe or chevrons), in a sheet that fits the month | `UICalendarView`'s ~67 pt rows can't be changed, and the inline date picker can't mark days; you allowed a custom component |
| M2-24 | iPhone Aa sheet: two font tiles that preview themselves, the width segmented control, counts; every small sheet (`FittingSheet`) is exactly its content's height | Your note: too much empty space |
| M2-25 | Keyboard bar gets `#` (paragraph → H2 → H3 → paragraph); all tools are equal 46 pt circles | Your notes: add #; icons looked off-center |
| M2-26 | `[[` suggestions: pills align to the top; **New Page** / **Create "…"** is a button pinned at the trailing end, always there | Your note |
| M2-27 | iPhone Library: drag a page to reorder or nest it (diffable reordering); Move… stays in the menus | Your note: move pages |
| M2-28 | Access application "bit sign-in" covers only `bit.ij5.dev/api/auth`, ij5.dev login only (instant auth), your reusable "hl owner (no puzzle sign-in)" policy; the Worker runs only on the custom domain (`workers_dev: false`) | Defense in depth; one login path |
| M2-29 | iPhone search: closing doesn't rebuild the results list during the dismiss animation | The hitch you saw on ✕ |
| M2-30 | A caret on an empty line is a full body line tall (iPhone: `caretRect(for:)`; Mac: the `NSTextInsertionIndicator` frame); blank lines keep their compact 60% height | Your note: the caret looked tiny on empty lines. Blank lines are short by our design (M1), not Apple's, and the caret inherited it |
| M2-31 | Korean writing, small fixes: all stored, pasted and exported text is Unicode NFC; counts lead with characters on mostly-Korean pages ("1,234 characters", in English), with "N of …" for a selection on the Mac and "with/without spaces" in Aa; reading time by characters (~500/min); Korean print uses `lang: "ko"` without hyphenation | Your note. NFD Hangul broke search, counts and merges silently; Korean counts 글자 수, not words |

## 15d. Decisions made during M3

| # | Decision | Why |
|---|---|---|
| M3-1 | Korean spelling additions: a bundled list of 국립국어원 frequent misspellings (몇일, 금새, 왠만, 되요, 않돼, -ㄹ께, 함으로서…) and dependent-noun spacing rules (수 있다, 것, 거, 데, 만큼, 뿐, 줄, 수밖에), each with an exception list so correct text is never flagged (0 flags on your 36 KB report). Mac: added to the system checker's results for the same changed range and drawn with `setSpellingState` (the view draws only where its own checker flagged); fixes, Ignore, Learn replace the system's section of the context menu. iPhone: checked when typing pauses, for changed lines only, drawn as the system's red dots while editing; a tap opens fixes / Ignore / Learn Spelling. No network, no AI | Your request. Neither SDK lets an app add words to the checker; the Mac's delegate lets us add results, UIKit has no hook |
| M3-2 | Korean search: a `page_search` shadow table (plain text with spaces removed, and its 초성 form) with its own trigram index; Hangul terms ignore spacing, 초성 terms match bodies; snippets match the same way. The page's own trigram index stays | Cheapest that works for short Korean words too (LIKE for <3 characters) |
| M3-3 | 원고지 매수 in Aa on Korean pages: rows of 20 squares, a paragraph starts with an indent square and a new row, 10 rows a sheet | How manuscript paper counts, not characters ÷ 200 |
| M3-4 | A page under a parent another device deleted for good comes back at the top level as a normal local op (test) | Otherwise it dangles, invisible in every tree |
| M3-5 | **Mac: no resized caret.** The empty-line caret growing (M2-30, then a frame watcher) is removed; the Mac draws AppKit's own caret. iPhone keeps its taller caret on empty lines through UIKit's `caretRect(for:)` | Your call ("kill the fake text caret"). On screen, M2-30's resize was undone by AppKit; the watcher that fixed it still fought AppKit's own indicator |
| M3-6 | Slash commands: `/` at a line start or after a space, letters only; the same completion UI as `[[`/`@`. Block commands rewrite the line (an empty line gets the block; text becomes a task/heading/quote); table/code/math/divider go on their own lines; `/date` → `@`, `/link` → `[[`. English and Korean aliases (표, 할일, 수식…) | PLAN §3; no new UI |
| M3-7 | `NSTextTable` spike: on macOS 27 and iOS 27 a TextKit 2 view draws the grid and cells are editable, but it falls back to TextKit 1 as soon as the table is drawn. D8 stands | research/m3, screenshots |
| M3-8 | Tables: the pipe text is the storage; its first line reserves the table's height (fixed row height) and the rest collapse to 0.01 pt; a native view sits over that space (no attachment character in storage). Mac: a stock `NSTableView`, booktabs rules, click-to-edit cells (raw markdown while editing, rendered otherwise), Tab/Return, ⌘↩/⇧⌘↩ rows, ⌥⌘→/⌥⌘← columns, hover +, header sort (`sort=`), resize (`widths=`), rename, context menu. iPhone: a drawn grid (edge to edge, scrolls sideways when wide), tap → stock edit sheet, long-press menu. Every change is one undoable text edit; `markdown()` never pads columns, so a cell edit changes one line | D8 with your notes: beautiful and functional on both |
| M3-9 | **Tables never show their pipes** (your call): the caret skips over a table; Backspace/Delete at its edges don't merge text into it; Delete Table / Copy as Markdown in its menus | You don't need syntax at the caret for tables; inline markers keep live preview |
| M3-10 | iPhone edits from a sheet go to the text storage directly with our own undo | UIKit's `replace(_:withText:)` on a view that isn't first responder turned `---` into em dashes regardless of `smartDashesType` |
| M3-11 | Korean line breaking in print: Typst's default (between syllables, justified), the book convention and what your AMS template does | Boxing each word (keep-all) left wide gaps in justified lines (your note: "looks weird") |
| M3-12 | Print templates: **Simple** (Font: Pretendard or New York; each font has its own tuned design underneath: `minimal.typ`, `essay.typ`), **Report** (your AMS template: Computer Modern + Noto Serif KR set medium at 0.85×, abstract from `> [!abstract]` under the title, numbered small-caps sections, running header), **Speech** (your speech.typ: script, then notecards from `## Notecards` or one per section), **Letter** (Font setting; `— Name` line as signature), **Handout** (Font setting; two columns). Notebook dropped. The default is Simple; the font follows the page's Aa font unless you pick one | Your notes: combine Minimal and Essay into one with a font setting, different designs underneath; kill Notebook; a Pretendard Letter |
| M3-13 | Print fonts bundled as resources: Pretendard 4 weights and Noto Serif KR Medium/Bold, subset to Latin + Hangul + punctuation (no Hanja: Nanum Myeongjo covers it), New Computer Modern 4 + Math, DejaVu Sans Mono 2. typst-assets fonts out of the binary, fat LTO, Release stripped (dSYMs kept). Mac app 70 → 55 MB with 27 MB of fonts inside | You asked to keep size sane; Noto Serif KR is 7.7 MB a weight unsubset |
| M3-14 | `printTemplate` is a synced page field (`simple`, or `simple:serif` with an explicit font). Clients only send fields and entities the server lists in `GET /api/health` (`features`); the server now strips unknown fields instead of rejecting the whole op | An M2 server rejected a whole op for one unknown field, and the client then dropped it (a coalesced body edit with it) |
| M3-15 | Math: `$…$` inline and `$$` blocks in the parser (prices like `$5 and $10` stay text); LaTeX converted to Typst math (a practical subset, unknown commands print their name). On screen, formulas are rendered by the embedded Typst with the print math font, cached as masks drawn in the text colour by the layout fragment; the source shows at the caret | One renderer for screen and paper; no SwiftMath dependency |
| M3-16 | Images and files: `![name](blob:<sha>)` on its own line; files by SHA-256 next to the database; uploaded to R2 by the engine (`PUT /api/blobs/<sha>`, hash checked, 50 MB cap), downloaded on demand; blob GC in the hourly alarm (unreferenced, older than a week). Shown by the layout fragment: one image at its aspect (capped height), consecutive images as a gallery (rows of three, 4:3 crops), PDFs and other files as chips; click/tap → Quick Look. Paste/drop (Mac), paste and the photo picker (iPhone), `/image` | PLAN §18.5 |
| M3-17 | Revisions sync as their own `revision` entity, conflict losers only ("sync", "conflict"); edit snapshots stay local | The losing version is on every device (M2-17); edit snapshots would fill the server |
| M3-18 | Mac attachment clicks use a click recognizer that begins only over an attachment | Overriding `mouseDown` puts NSTextView 27's selection gestures in compatibility mode |
| M3-19 | Print/Export: Mac File ▸ Print… (⌘P) and Export as PDF… (⇧⌘P) open one AppKit sheet (stock list of templates, live preview on paper, Font control); iPhone ⋯ ▸ Print or Export… opens a picker (live thumbnails, Font control) then the share sheet (Print, Files, AirDrop) | Your notes: no SwiftUI there |

## 15e. Decisions made during M4

| # | Decision | Why |
|---|---|---|
| M4-1 | iPhone tables edit in place: a tap on a cell puts a field over it (value selected, raw markdown); Return goes to the next cell and ends on the last one; Tab / ⇧Tab on a hardware keyboard move, and Tab past the end adds a row; each committed cell is one undoable storage edit of one line; the header row opens the sheet (columns, align, rows). While the field resigns, the text view refuses the focus UIKit hands it | Your todo. Without the refusal, UIKit's focus system made the text view first responder and revealed the title's `#` |
| M4-2 | iPhone keyboard bar: a photo-or-file button (stock menu: Photo Library, Choose File…); attachments replace a line that is only a list/task/quote marker | Your note; `/image` on a fresh task line left an empty checkbox |
| M4-3 | Properties are typed values (`{type, value}`) in a `props` JSON column, synced **one field per key** (`props.<key>`), so per-key LWW is the existing per-field LWW (client clocks, server snapshot, outbox stripping all unchanged). A removed key sends `null` and keeps its clock. A loose page keys by name; a collection row by the column's stable key | Per-key clocks without a second merge mechanism; renaming a column never touches rows |
| M4-4 | A column's type change reads every row as the new type (`coerced`), never rewrites rows | A schema change against a row edit can't conflict (test) |
| M4-5 | Q-E grid: laid over the title's paragraph spacing (the text grows a gap, the grid sits in it), like tables; hidden when empty. A row shows its collection's columns; Add Property on a row adds a column to the collection (and says so on iPhone) | Storage stays markdown; one grid on both platforms |
| M4-6 | Collections: `schema` and `views` are whole synced fields; each view (Table, List, Gallery) has its own sort and filters; which view you look at is per device (local). New rows start with the active `is`/checked filters, so they stay visible | Notion's model, minus formulas and relations (Q33) |
| M4-7 | Mac: a collection page shows its rows under its text in a pane (left edge on the text, up to 760 pt wide), with a quiet toolbar: view switcher, Sort and Filter pull-downs, New. Table = stock `NSTableView` in the M3 look, stock control per type (field, pop-up, token field, date popover, checkbox); title click opens the page | D9; the M3 table look and controls |
| M4-8 | iPhone: a collection opens in its own screen with a stock large title, the views as tabs (segmented control, your call), Sort/Filter/New in the toolbar. Table = a small 2-D grid layout (header pinned, rows reused); List = stock inset-grouped list; Gallery = Photos-style tiles. Touch and hold any row: Open / Move to Trash; stock empty states | Your call after the audit: keep the screen, borrow visible view tabs from Notion/Mac. Inline rows under the text would build every row at once on UIKit |
| M4-9 | `bit-view` blocks are reserved and collapsed like tables (caret skips, Backspace can't merge); Mac: the full pane (8 rows max, "N more →"), its switcher rewrites `view=`, its menu removes the block; iPhone: a compact view (6 rows / a row of tiles). `/collection` inserts one | §3 dialect; text stays the source |
| M4-10 | Share links: `ShareSync` (BitKit) makes the server match the synced `share` field. Snapshot uploads once (Update re-uploads), Live re-uploads after changes (2 s debounce), Off deletes; any device without its own upload of a share puts it up; the server's share GC removes shares whose page no longer points at them (1 h grace) | Off works even when the uploading device is offline; tested in FakeVault |
| M4-11 | Share pages are rendered on the device (`HTMLRenderer`, the editor's parse) with the print structure in CSS, math as SVG from the embedded Typst (sized in em, `currentColor`), system fonts only, no scripts; served with `noindex`, a strict CSP, `no-referrer`. Images are copied server-side to `share/<slug>/b/<sha>`; blobs the server lacks are reported, uploaded, and the page put again | Your call: shared pages include images; the blob store is never exposed |
| M4-12 | Slugs: random 22 characters by default; **you can set your own** (Edit Link, 3–64 letters/digits/hyphens), claimed on the server first (409 if another page holds it) | Your question "let me set in app?": yes, with the guessability warning |
| M4-13 | Server: features `props`, `collections`, `shares`; `PUT/DELETE /api/share/<slug>`, public `GET /s/<slug>`; blob GC only touches bare SHA keys; `/api/stats`. **Deployed** (your OK); `/s/*` verified public, `/api/auth` still behind Access | §19.4 |
| M4-14 | Table sideways scrollers sit under the bottom rule, mini on the Mac | Your note: too prominent over the last row |
| M4-15 | Mac gallery: cards at least 176 pt, filling the row (4 a row on a collection page); thumbnails aspect-fill on a plain layer | Your note |
| M4-16 | Row previews cached by `updatedAt`; table cells reused per type; pop-up menus rebuilt only when options change | 500-row refresh 53 → 22 ms; fewer dropped frames |
| M4-17 | Previews (gallery, Recent cards) skip image lines, fences and table rules | Raw `![…](blob:…)` showed in cards |
| M4-19 | **Dated collection rows join "Due today"** (and today lists overdue rows and unchecked tasks with their date). A row is done when a checkbox of it is checked or a select says Done | Your call on 2-10: both task models stay, and they meet in the agenda |
| M4-20 | iPhone keeps a collection's text one tap away (the preview under the title opens the editor); the Mac keeps it inline | Your call on 12-2 |
| M4-21 | Image width and caption will be stored Obsidian style: `![name|320](blob:…)` and a caption line right after the image | Your call on 6-4 (built in a later milestone, §21) |
| M4-22 | Collection rows stay out of the sidebar and the Library tree; the collection shows its row count | 2-1 / 11-1: a big collection buried the tree |
| M4-23 | Daily R2 backups of the vault snapshot (`backup/<date>.json.gz`, 30 days) | 9-1: the vault is one Durable Object, and compaction drops old ops |
| M4-24 | Properties follow a move: out of a collection, column keys become names; into one, names (any case) become its columns, read as the column's type (test) | Your OK: a row moved out kept its values hidden |
| M4-25 | `#tags` stay search-only; pinned pages stay in the tree too (like Finder's Favorites); quick notes keep going into today's note | Your answers |
| M4-26 | Settings ▸ Journal: **Week starts on** (Monday by default, or Sunday; the Journal month grid and the coming calendar views use it) and **Edit Daily Template…** | Your answers; closes Q-I |
| M4-27 | iPhone collection table: the sideways indicator sits under the table's bottom rule, not at the bottom of the screen | Your note |
| M4-28 | No built-in importer: notes come from Obsidian and Notion through agents, using the agent API (M8). The milestone order M5 → M6 → M7 → M8 is confirmed. Server deployed with daily backups; the book PDF scrubbed from `m4`'s history | Your answers |
| M4-18 | iPhone design audit: stock large title, system margins, plain row titles, Photos-style tiles in collections and in pages, "Add text…" for an empty collection text | Your notes |


## 15f. Decisions made during M5

| # | Decision | Why |
|---|---|---|
| M5-1 | **Recurrence syntax as proposed** (5-4): a rule right after a task's date, `@2026-12-01 every week`; also `every day`, `every 2 weeks`, `every month`, `every year`, `every mon, thu`, `every weekday`, and the Korean `매일`, `매주`, `격주`, `매달`/`매월`, `매년`. Checking such a task writes the next date into the same line (it stays unchecked); the next date steps past today, so a weekly task checked three weeks late comes back next week. One path for the editor, the Due today list and the Tasks view (`EditCommands.toggleTask`) | Your proposal, unchanged; Korean words added (an extension, not a change). Stepping past today avoids a pile of instant repeats |
| M5-2 | Tasks view (5-3): unchecked task lines and dated collection rows, grouped Overdue / Today / Upcoming / No Date. A task's date is its `@date` only (an undated line in an old daily note is No Date, as in the agenda). Rows of a collection that **can't mark a row done** (no checkbox column, no Done-like select option: a reading log) never go overdue, in Tasks and in Due today; checking a row in Tasks sets its first checkbox, else its Done option | A log's past rows aren't late work; without this, every dated log row stays overdue forever |
| M5-3 | Journal stream (5-1): every day that has a daily note, newest first, plus today; a day whose note has nothing beyond its title and the template is marked blank (the stream may fold it). Future days with a note show above today | One cheap indexed query, so the stream can follow every save |
| M5-4 | Property order (3-2): a synced `propOrder` field (one JSON array, gated on the server's `propOrder` feature), new properties go at the end, a rename keeps its place, moving a row out of a collection takes the columns' order. **Needs a Worker deploy** to sync; until then the order stays on the device | Per-key LWW stays for values; the order is one decision |
| M5-5 | Property registry (3-1): names across loose pages and schemas, any case; the type is the one most used (a schema column counts double); a select's options are the columns' options, then values in use | One vocabulary without a new synced entity |
| M5-6 | Unlinked mentions (4-1): the title and aliases (2+ characters) as plain text outside links, code, math, dates and tags, never on a title line; Latin names match whole words, Korean names may take a particle (도쿄에서). Link writes `[[text as written|p:id]]` | The sentence reads the same after linking |
| M5-7 | Calendar (2-3) is a fourth view kind; collections made before M5 get a default one (not stored until changed). Its date column is the view's own (`dateKey`) or the first date column. Share pages show it as a dated list | No migration of existing collections |
| M5-8 | **Journal stream, empty days** (your call): only days with writing show, plus today and any day opened there this session; where days are skipped, a quiet gap marker ("3 days", or the day itself) sits between them, and a click picks a day to write in. A calendar button (Mac toolbar, iPhone nav bar) and Go ▸ Go to Date… (⇧⌘D) open any day in place. The sidebar / Library no longer lists the days (your note) | A dense stream; adding a day is one click |
| M5-9 | Mac: Journal and Tasks are places in the window (sidebar rows: Today, Tasks with its overdue + today count, Journal; Go ▸ Journal ⇧⌘J, Tasks ⇧⌘K), in the back/forward history and window restoration. The journal is a stock view-based table, one live text view per visible day; Tasks a stock table with group rows in a 720 pt column | One window, stock navigation; a year of days opens in ~56 ms |
| M5-10 | Mac footer: dated rows in Due today get the same checkbox as tasks (it marks the row done), repeating tasks show `arrow.clockwise`; Unlinked mentions sit under the backlinks with a Link button each | §20.6 note: the footer matches the iPhone's checkboxes |
| M5-11 | **iPhone drill-in is the page itself** (12-1, your call): a page with children opens its editor, and its children follow the text as bit's dotted list (dots and type of a `- ` list, nested, chevrons and counts), ending in a quiet "New page" row; a tap on the empty space puts the caret at the end of the text. The Library's chevron still expands in place | Writing and browsing on one screen, like the Mac's collection pane under the text |
| M5-12 | **iPhone collection screen is the page itself too** (your call; replaces M4-20 there): its text is editable in place at the top, then the view tabs (pinned under the bar once the text scrolls away), then the rows, still reused cells in one collection view | Same as M5-11; rows stay reused, so 500 rows stay cheap |
| M5-13 | Calendar views (both apps) always show six full weeks, the neighboring months' days dimmed, one pixel-rounded 7-column model, today a filled accent circle, row chips under the day number, "+N"; months page sideways on iPhone; Show By picks the date column when there are several (your notes on alignment) | Paging never changes the height; Calendar.app's month view |
| M5-14 | Cursors (Mac): arrow by default over anything laid on the text, I-beam only over editable text and fields, pointing hand only on link-style titles and attachments; calendar chips, cards and list rows keep the arrow | §20.6; overlays own their cursor rects |
| M5-15 | Photos still loading: a static card with the SF Symbol `photo` at the final size (a single image at its stored aspect, gallery cells 4:3), one 0.2 s fade-in, no shimmer, the text never moves. A photo still downloading from another device holds 4:3 and takes its shape once on arrival (blobs don't sync their pixel size) | Your note; a server change would be needed to avoid the one reshape |
| M5-16 | iPhone property order: Reorder… in a property's menu opens a stock list in edit mode (the label is already a menu button, so touch and hold can't be a drag) | Stock, no gesture conflict |
| M5-17 | iPhone journal: day headers are 22 pt, not the page title's 34 pt (your note); Journal and Tasks are rows under Today, the Library toolbar has no calendar button; a calendar `bit-view` block lists the coming dated rows; the collection screen's nav bar shows the title once the text scrolls away. Journal days have their own undo (reusing a cell for another day never clears another day's history) | Your notes; undo safety |
| M5-18 | **No Spotlight, Shortcuts or App Intents** (your call, confirms §0.6); the local graph (4-4) is dropped from M7; **stock springs, not Wave** (it has no Swift 6 release and calls back off the main thread on the Mac; `UIView.animate(springDuration:bounce:)` and `NSAnimationContext` springs cover bit's cases); `main` is fast-forwarded to the latest milestone and is the default branch of the public repo | Your answers; research/design-pass/wave.md |
| M5-19 | **Brand**: the mark is a lowercase b made of a 1 and a 0 (a stroke and a ring), the stroke a vermilion text caret (주홍 juhong, P3 0.95 0.27 0.13, sRGB `#F53B12`) in front of an ink ring; one Icon Composer document (`Apps/Shared/AppIcon.icon`) for both apps, all six renditions. Juhong appears only in the icon, the wordmark and share pages; the app keeps the system accent (a red-orange tint would collide with destructive and overdue red). Guide: research/brand/brand.md | Fable's pick of three directions; the only one that says the name and holds at 16 px |
| M5-20 | **Untangle pass** (six rounds): launch flags in one `LaunchOptions` and test hooks in `LaunchHooks` per app; the store split by feature with task/journal rules on the model; one dialect layer for both renderers; one date vocabulary; one editor core for both text views; shared footer, completion and linger models. Behavior unchanged except the bugs listed in research/untangle/decisions.md §4; formats unchanged | The owner's call (untangle-codebase skill); every fix answers "should these change together?" |
| M5-21 | **Mac Settings window**: toolbar panes (General, Journal, Sync), each a grouped SwiftUI form; the window fits each pane. Default font and width (Mac) and the daily note title language (System / English / 한국어, both apps) are device preferences: they name and style new things only, never rewrite pages | fayazara/macos-app-skills settings-ui, HIG Settings |
| M5-22 | **Mac menus**: full Edit menu (Text Replacement on; smart quotes and dashes off but remembered; no grammar or autocorrect), File parity (Rename, Move To, Duplicate ⇧⌘S, Pin, Icon & Color, Share, Copy Link, Move to Trash ⌘⌫), an Insert menu mirroring the slash commands, Format check marks, a Help menu with system search, a Dock menu. ⌘⌫ in text deletes to the line start; only outside text does it trash | HIG menus; Finder's ⌘⌫ |
| M5-23 | **Duplicate** makes "<title> copy" with properties, icon and page settings, not children, pin, share link or history. **Share** sends the page as a `.md` file plus its link (both apps); PDF stays in Export and Print | Least surprise; a share link is per page |
| M5-24 | **Trash without asking, with Undo**: Mac Delete or ⌘⌫ in the sidebar, iPhone swipe; iPhone Trash and Move are undo steps (shake, three fingers, ⌘Z) on their own undo manager. Undo steps are named on both apps, and undo scrolls to the change | Trash is itself the safety net; HIG prefers undo to confirmation |
| M5-25 | **Tasks**: Reschedule (Today, Tomorrow, Next Week, Pick Date) rewrites the line's first `@date` (Mac right-click, iPhone swipe and menu); Tasks rows get a task menu, not the page menu (Trash can't remove a daily note from there); iPhone New Task writes into today's note; Mac Tasks takes the keyboard (arrows, Space checks, Return opens) | A task lives in a page; the page menu belongs to the page |
| M5-26 | **Drag and drop**: a page drags out as a `.md` file or a link; dropped `.md` / `.txt` files become pages (sidebar) or text (editor) | Text is text |
| M5-27 | **iPhone**: one page menu everywhere (Library, editor ⋯, rows, search); a daily note's ‹ › in the bottom toolbar; the Aa sheet leaves the page undimmed; Settings at half height; hardware-keyboard shortcuts copy the Mac's keys and titles, and the formatting bar hides with a hardware keyboard; state restoration for collections, Journal and Tasks; Quick Look full screen, zooming from the tapped attachment and paging through all of them (Mac too); the editor's first text view is pre-built while idle after launch | Native conventions; first editor open 97 to 35 ms |
| M5-28 | **Motion**: no Wave dependency; stock springs only where research/design-pass/wave.md lists them (Tasks checkbox, a leaving Tasks row); nothing animates on typing, keyboard actions or place switching. Mac journal day headers 22 pt like the iPhone. Tabs follow the system "Prefer tabs" setting. Handoff waits for M9 | The owner's taste: quiet, native, keyboard first |

## 15g. Decisions made during M6

| # | Decision | Why |
|---|---|---|
| M6-1 | **Named views** (2-6): `CollectionView` gets `name`; a stored list whose views have names is authoritative (a deleted kind stays deleted), a list without names (M4/M5) is still completed with one view per kind. Any number of views of a kind; New View, Rename, Duplicate ("<name> copy"), Delete (never the last), reorder. `bit-view view=` names an id, a kind name resolves to the first of that kind. Which view you look at stays per device | Notion's views without new storage; old collections read unchanged |
| M6-2 | **Group by** (2-4): per view `group`, a select (option order, then other values, then "No <Property>"), multi-select (a row in each of its groups) or checkbox (Checked / Unchecked); sections in table, list, gallery (not calendar); count in the header; folds per device and view; + in a header starts the row with that value; sort applies within groups | §21 |
| M6-3 | **Filters** (2-5): `match: all \| any`; ops per type (text, URL, title: contains / does not contain / is / is not / empty; number: = ≠ < > ≤ ≥ / empty; date: is / before / after and today, this week, past, next 7 days, overdue (M5-2's done rules); select is / is not; multi contains; checkbox; page link contains); relative dates evaluated each day; filters decode one by one (an unknown op skips only itself); new rows take filter values only under All. Mac: stock `NSPredicateEditor` in a popover; iPhone: an inset-grouped sheet | Finder's smart-folder editor is the stock control for exactly this |
| M6-4 | **Row templates** (2-7): one `kind: template` page under the collection, id derived from the collection id (UUIDv5), never a row, never in the tree, search, Tasks or the journal; New (and a group's +, a calendar day) copies its text after the title, its properties (filter and group values win) and icon | The daily template's model (M1-19), reused |
| M6-5 | **Page-link property** (2-8): type `page`, the value an array of `[[Title\|p:id]]` strings shown with each id's current title; property links go into the link index, so backlinks list them ("<Property> property"); no rollups. Server feature `pageLinks` | Text is text; backlinks for free |
| M6-6 | **Tags** (3-3): a multi-select property named Tags (any case) counts with inline `#tags`; `#tag` search finds both; `#` alone lists every tag with counts (the tags list); clicking or tapping an inline `#tag` searches it; Tags options suggest known tags. Tags stay out of the sidebar (Q25) | One notion of a tag; no new place |
| M6-7 | **Front matter import** (3-5): a YAML subset, never an error (what it can't read is text); types inferred; `title`, `aliases`, `tags`; collection columns matched any case (M4-24). For dropped, pasted and imported `.md` files (Mac File ▸ Import Markdown…, iPhone Library ⋯ ▸ Import Markdown…) and M8's API. Export then import keeps properties (test) | §21; the agent API's way in |
| M6-8 | **Saved searches** (8-3): a page of kind `search`, its query a synced field `query`; top level, in a Searches section (Mac sidebar between Pinned and Pages, iPhone Library), live results (Mac: a place like Tasks; iPhone: a screen), saved from the search UI. Server feature `searches`; until the server has it, those pages stay on the device (held in the outbox, never stripped into notes) | Pages give sync, order, pin, rename and trash for free |
| M6-9 | **Editable embeds on iPhone** (2-9): a `bit-view` block is the collection screen's own cells (`CollectionCells`), editing in place, 6 rows then "N more"; its title's menu picks the view | One iPhone cell layer for screen and block |
| M6-10 | Empty groups are left out (also an empty "No …") | Every option as a header is noise under filters |
| M6-11 | A new row template's text is the constant `# Row Template`; Remove moves it to the Trash, unlisted | Two devices make the same base for the merge |
| M6-12 | Mac: views reorder with Move View Left / Right in the views menu; extra views overflow into it | The stock segmented control doesn't drag |
| M6-13 | Mac page links are a stock `NSTokenField` with its own title completion; a token opens from its menu | The token field owns its field editor |
| M6-14 | Saved searches are `Place.page(id)`: history, restoration and new windows work unchanged; the content picks the results view by kind | No fourth place type |
| M6-15 | Front matter keys a bit export writes (`id`, `kind`, `created`…) are page settings only when the file has an `id:`; elsewhere (Obsidian) they're ordinary properties; date-times become dates; a body without a title line gets `title:` or the file name | Round trip for bit files without misreading others |
| M6-16 | A `.md` file dropped or pasted into a page becomes a subpage (a row in a collection) with a link where it landed; other text files still insert their text | Text is text, a file is a page |
| M6-17 | `#a` matches `#a` and nested `#a/…`, not tags that only start with `a`; `#pre` in search lists matching tags until a whole tag is typed | Obsidian's nested tags |
| M6-18 | iPhone: blocks in a page don't group; the filter sheet saves each change at once (no Cancel); Save Search is the results' first row; a tap on `#tag` searches (tap beside it to edit) | Six rows under headers read badly; a live sheet needs no Cancel |

## 15h. Decisions made during M7

| # | Decision | Why |
|---|---|---|
| M7-1 | **Heading links** (4-2): `[[Title › Heading\|p:id#Heading]]`, the heading's text as written (any case, first match; missing → the page's top); `[[Page#` and `[[#` complete headings; opening puts the caret at the heading; backlinks ignore the anchor; share pages link to heading anchors, export to `Title.md#slug` | No slugs in storage; reads like Obsidian |
| M7-2 | **Link previews** (11-4): one shared "page start" model; Mac: a transient `NSPopover` after a 0.5 s hover; iPhone: the system context-menu preview on touch and hold, with Open and Copy Link | Stock on both |
| M7-3 | **Image width and caption** (6-4, M4-21): `![name\|320](blob:…)` (Obsidian's syntax), snaps to 25 / 50 / 75 / 100 % and the original; a caption is a line directly after an image (or gallery) that is wholly `*…*`; print (`figure`) and share pages (`<figure>`) follow | Text is text; the one new reading of old text is an emphasized line under an image |
| M7-4 | **Gallery reorder** (6-5): drag an image within a gallery, into another or between lines; one undoable line move | §21 |
| M7-5 | **Mac split view** (11-2): two editors in a stock `NSSplitView`, each with its own page, history and Aa; the focused one drives toolbar, title and sidebar; restored | §21 |
| M7-6 | **Revision diff** (9-2): Revert To shows a paragraph diff (the merge's line LCS), unchanged runs folded, before restoring through M2-9's path | Never revert blind |
| M7-7 | **Share previews** (10-2): favicon, touch icon (Worker static assets behind feature `icons`), and a 1200 × 630 title card rendered on the device when a page has no image | Branding exists (M5-19) |
| M7-8 | UX pass and iPhone polish alongside (Tags pills clip; Library ⋯ in sections; Trash empty state and row menu; the Aa sheet hides the keyboard) | §20.6, §20.7 |
| M7-9 | The caption is the line's own text, styled small, secondary, centered under its image: edited in place with IME, undo and spelling | Text is text |
| M7-10 | Print no longer prints an image's file name as its caption; only a caption line prints | Print follows the editor (M0-1) |
| M7-11 | A chosen width lifts M3's height cap (an image without a width keeps it) | A width is a deliberate choice |
| M7-12 | Heading text in a link is the heading as shown (markers dropped, NFC); share anchors are GitHub slugs | Matches what you see |
| M7-13 | `[[Page#` splits at the last `#`: a `#` in a query means headings (also in the page-link sheet) | Rare titles with `#` lose that search |
| M7-14 | The diff shows what reverting would do (current → version): red goes away, green comes back | One direction on both apps |
| M7-15 | Split View opens with the same page in the new pane, which takes the focus; no extra focus marker (Xcode's way) | Least surprise |
| M7-16 | The title card is a blob (`Link Preview.png`, deterministic bytes per title), synced like attachments | Reuses the share's image path |
| M7-17 | Mac image menu sizes by name (Small 25 %, Medium 50 %, Large 75 %, Full Width, Actual Size) | Keyboard and trackpad free |
| M7-18 | **iPhone: a tap on an image selects it** (outline, handle, edit menu: Open, Add Caption, Reset Size), a tap on the selected image opens it; touch and hold lifts it for a drag (changes M5-27's one tap opens) | Pages and Freeform; the handle needs a selection |
| M7-19 | Copy Link in a link's menu copies the link itself (pastes as the same link); deleting from the Trash asks first (moving to it still never asks) | The page menu's Copy Link stays the share URL; deleting for good can't be undone |
| M7-20 | On iPhone, a heading link scrolls to the heading without bringing up the keyboard (the Mac puts the caret there) | Opening a page on a phone shouldn't summon the keyboard; m7-b had proposed focusing |

## 15i. Decisions made during M8

| # | Decision | Why |
|---|---|---|
| M8-1 | **Local transport**: the Mac app listens on a Unix socket next to its store (0600, same-user peers, newline JSON-RPC); the `bit` CLI inside the app (`Contents/Helpers/bit`, Install Command Line Tool… in Settings ▸ General) and `bit mcp` (MCP over stdio); offline reads open the database read-only, writes start the app hidden | Agents never touch the database or op log; edits sync like yours (§7) |
| M8-2 | **Writes as an agent**: ops from `agent-<name>`; a synced revision "agent: <name>" before every body change; `update_page` against a `baseUpdated` goes through the paragraph merge (M1-8) | Revert To undoes any agent edit; an agent never overwrites what you typed since it read |
| M8-3 | **Remote auth: agent tokens** minted in Settings ▸ Agents (Read Only / Read and Write, shown once, revocable), hashed in the Vault, never holding back compaction. **Changes §6 C** (Access service tokens) | Service tokens need an Access change per agent and have no read-only scope |
| M8-4 | **Remote API**: `POST /api/agent/<tool>` and a stateless MCP endpoint `POST /mcp`, bearer agent token; reads from the snapshot; writes are ops the Vault sequences as the agent's device; 60 writes a minute per token. Deployed (feature `agents`) | Works with the Mac off |
| M8-5 | Remote writes carry a `revision` op (reason `agent`) with the body before the change | Every device can revert an agent edit |
| M8-6 | **Bulk import** (`import`): front matter, folders as parent pages, Obsidian and Notion names and links resolved to `[[Title\|p:id]]` (headings per M7-1), embeds as blobs, a Notion CSV as a collection, `dryRun`, resumable | Migration from Obsidian and Notion through agents (M4-28) |
| M8-7 | Tests: tool round trips on scratch stores; the Worker's routes against `wrangler dev` (`Server/test/agent-api.mjs`); a remote write reaching two engines once (`AgentRemoteTests`, opt-in) | §20.8 |
| M8-8 | Shared fixtures (`Packages/BitKit/Tests/Fixtures/agent/`: a mini Obsidian vault, a Notion export, `expected.json`, `RULES.md`) pin local and remote import alike | One behavior in two languages |
| M8-9 | M7 follow-ups: `tools/shot.sh` by process id; iPhone block edits keep undo; heading links on iPhone don't raise the keyboard; the page-link sheet finds `#` titles | Found in M7 |
| M8-10 | The hidden import key is `_source` | Real vaults use `source:` |
| M8-11 | A local merge base is a body this app process handed out; an unknown base is `conflict`. On the Worker the base is the op log's body at that time; compacted away → `conflict` | Refusing beats overwriting |
| M8-12 | Every agent body change keeps a synced revision (no 30-minute spacing) | Each edit undoable; coalescing proposed for the audit |
| M8-13 | A scratch store's socket is `<database>.sock` (or a hashed `$TMPDIR` name past 103 bytes) | Socket path limit; app and CLI agree |
| M8-14 | Auto-start opens your notes hidden, not activated, no window (`-BitNoWindow`); another store starts as its own process | Never routes a scratch request to your notes |
| M8-15 | The app quits on SIGTERM like ⌘Q (saves, removes the socket) | A `kill` from an agent or launchd loses nothing |
| M8-16 | Import keeps any referenced non-markdown file as a blob (50 MB cap); a folder without pages isn't a page | Attachment folders shouldn't become pages |
| M8-17 | Agent tokens are `bit_agent_` + 32 random bytes, SHA-256 at rest, their own table, no expiry | Secret scanners recognize them; never confused with device tokens |
| M8-18 | Error codes beyond the contract: `unauthorized` (401), `rate_limited` (429) | Agents can tell "token gone" and "slow down" from tool errors |
| M8-19 | The Worker's HLC for a write is at least 1 ms past every clock of the page | A device clock running ahead can't make an agent edit lose |
| M8-20 | Remote `append_daily` without `date` uses the caller's time zone; a remote-made daily note's title is English | The Worker has no locale; agents should pass `date` |
| M8-21 | Remote search: a plain case-insensitive match (titles, bodies, "Name: value", `#tags`), no Korean spacing or 초성 | No FTS on the server |
| M8-22 | `/mcp` is stateless (no sessions or SSE), refuses a foreign `Origin`, marks read-only tools | MCP's DNS-rebinding guard |
| M8-23 | Settings ▸ Agents: a Mac pane and an iPhone row, only when signed in and the server lists `agents`; a dialog in a Settings form hangs on a row, never a Section | A Form copies Section modifiers onto every row (it closed Settings) |
| M8-24 | **Revision diff, GitHub style** (your feedback, replaces M7-6's look): hunks with 3 lines of context, two line-number gutters, `+`/`−`, red/green rows, changed words highlighted (paired when over half their words match), folded gaps open in place, `+N −M`; unified only | Your request ("like diffs.com or GitHub"); `@pierre/diffs` is JavaScript, so native with the standard library's `difference(from:)` |
| M8-25 | **Mac signing with the Apple Development certificate** when a team is set (ad hoc otherwise), no provisioning profile; the sync token is read once a launch | Your note: the Keychain asked twice on launch. A stable identity keeps the Keychain item's ACL across builds (one last Always Allow); also what Handoff needs (M9) |

## 15j. Decisions made during M9

| # | Decision | Why |
|---|---|---|
| M9-1 | **Discovery and transport**: Bonjour `_bit-peer._tcp` over Network.framework with peer to peer (AWDL) on; one connection per device pair (the lower id dials); length-prefixed JSON frames. Mac: while running and awake; iPhone: in the foreground only, flushed (3 s, with the server's 8 s) in the one background task before peers stop | Nearby devices agree in about 0.3 s with or without internet; nothing runs in the background |
| M9-2 | **A vault peer key**: 32 random bytes from `GET /api/peer-key` (device token, feature `peers`), cached in the Keychain, rotated when a device is revoked; **TLS 1.2 ECDHE-PSK (ChaCha20-Poly1305)** with HKDF(key) as the PSK, not 1.3 (Network.framework has no 1.3 external PSK); TXT record: a vault hash and the device id only | Only the vault's signed-in devices can connect or read; forward secrecy |
| M9-3 | **State, not log**: a changed page goes as its synced fields grouped by clock, applied through `applyRemote(.peer)` (per-field LWW, tombstones, 3-way bodies); `syncedBody` never moves; a peer body is remembered (`peer_body`) so the server's later copy is a no-op; attachments (≤ 50 MB) fetched from a connected peer first (M9-c4) and stored as not uploaded | Nothing a peer sends needs the server to fix it later |
| M9-4 | **Presence**: Open on <Device> (Mac sidebar and File menus; iPhone page menu, sharing section) with the caret's line; an incoming open shows the page at the line (iPhone only while active). No peer list, badge or spinner | Invisible sync (§0.3) |
| M9-5 | **Handoff**: one `NSUserActivity` `dev.ij5.bit.page` (page id or `:journal` / `:tasks`, plus `line`), shared with iPhone state restoration; continuing opens the place at the line, keyboard down | Exactly where you were |
| M9-6 | **Tests**: two-store peer tests, a loopback TLS test (wrong key can't connect), a seeded convergence fuzz (3–4 stores, server, peer channel, random ops and delivery orders; 40 seeds by default, 2,000 opt-in), the six-scenario end to end | The owner's "no weird behavior on local and web sync" |
| M9-7 | `-BitQuitAfterSnapshot` ends sheets and modal sessions before quitting | Test hook hung with a sheet up |
| M9-a1 | Peer watermarks are a local change number per entity (`peer_change`, triggers), not an HLC | Server values carry old clocks; triggers can't be forgotten |
| M9-a3 | Peers run only when signed in, the server lists `peers`, the key is cached, the vault has another device, and the app is active (`PeerPolicy`, one rule for both apps) | A one-device vault never sees the local network prompt |
| M9-a4 / a5 | Merge results never hold a line more often than the side with most of it; an extended paragraph replaces its shorter twin; reorder-only results take the newer side | Duplicated lines and ping-pong found by the fuzz |
| M9-a6 / a8 | A create is its own op with the clock of when the page was made; `syncedBody` only moves forward (`syncedClock`) | Today's note coming back or vanishing; regressions on late acks |
| M9-a7 / a9 | Synced revisions stay (hidden) on delete for good; a merge loser's revision uid is derived from page and text | Devices agree on revision lists; one kept loser per conflict |
| M9-a10 | Children move to the top level only when their parent was deleted for good | Peers deliver out of the server's causal order |
| M9-a11 | Attachments from a peer are stored as not uploaded | The origin may never reach the server |
| M9-B1…B6 | Handoff/restoration carry the line, keyboard down; `place` uses the Mac's `:journal` form (old form still read); a continued activity or incoming open is pushed on the Library's stack, a sheet with unsaved input keeps the screen; Open on <Device> first in the sharing section; one background task flushes peers and server; a newly signed-in device is noticed at the next refresh, no polling | Least surprise on the iPhone |
| M9-c1 | **Bodies carry their lineage** (`bodyVV`, a version vector by device, ≤ 64 entries; feature `bodyVV`); the merge base is the newest body both sides had; a body made apart from ours is merged, never replaced | Seeds 101, 139, 190: lost words came from a base the other side never saw |
| M9-c2 | **A delete for good is a floor**, on the Worker (`fold`) and every device: older fields go, newer ones wait hidden under it, a newer create brings them back; same result in any arrival order | Seed 100: today's note moved, deleted and re-made on three devices |
| M9-c3 | Peers skip what the other device has: its own values, a change it made to a state it had, server seqs it applied | The echo after each edit and the re-offer after a reconnect |
| M9-c5 | A nearby device that connects or reaches the server resets the sync backoff | An iPhone waited up to 60 s after an outage |
| M9-c6 | Ops without lineage (older builds) merge from a body older than the op and keep ours as a sync revision if a line would go | Mixed builds during the switch can't lose text |
| M9-c7 | Moves that form a loop are broken on apply (the newest move goes to the top level); tree queries stop on any loop | Two devices moving pages under each other looped until memory ran out |
| M9-c8 | Unsent edits to a page deleted elsewhere are still sent (hidden), and the text is also recovered as a new page | A peer may already have the edit |
| M9-c9 | When several newest common bodies exist, the base is their recursive merge, only when both lineages prove this device holds all of them; otherwise the lines they share | Two edits of one paragraph side by side went from 133 to 34 seeds in 2,000 without breaking convergence (design from a Fable review) |

## 15k. Decisions made after M9 (performance, rendering, parity, sync soak, design review)

Work on branch `perf` (2026-11-30 to 12-01). Details and proof in the results named; the owner's own calls are marked.

| # | Decision | Why / where |
|---|---|---|
| perf-1 | Writes never wait for the screens: every observation names the tables it reads and refetches on a reader after the commit; collections read rows as rows (fable-2-1) | A cell edit at 5,000 rows went from 0.7 s to 2 ms. `research/perf/results-phase2-fable.md` |
| perf-2 | Only the gallery cards on screen are built; the Mac pane reloads only changed rows; the 500-row table configures only what changed | The 5,000-card gallery opens in 0.16 s, not 11 s. `results-phase2-fable.md`, branch `table` |
| perf-3 | iPhone scrolling stops redrawing drawn paragraphs through one guarded private-class method with a stock fallback; `-BitShow pixels` guards it (fable-2-3) | 9.7 ms to 0.4 ms a step |
| perf-4 | Sort keys grow logarithmically and `midpoint` is iterative; the Worker's copy matches the Swift one | `results-phase2-opus.md` |
| perf-5 | Leftover speed items wait until asked (owner): typing restyle skips, the image pipeline, embed views, the paragraph style cache, final baselines | Only felt problems now |
| render-1 | Block geometry has one owner: embed heights, a second layout pass when the view grows, redraw without restyle, overlays placed in the same pass, one record per block, exact layout after edits, reveal keeps the image (A to H), on both apps | The owner's embed overlap and blank-below-image bugs. `results-rendering.md` |
| agent-1 | The Worker remembers the exact version it handed each agent token per page, so a `baseUpdated` in a frozen millisecond applies or merges (changes M8-4) | A 409 on `update_page`. `results-agentfix.md` |
| asks-1 | Open Quickly never selects Save Search by default; Return with no match beeps (owner) | Searches were saved by accident. `results-asks.md` |
| asks-2 | Due today shows 30 rows, then "N more in Tasks", which opens Tasks unfiltered (owner, perf-c-1) | Mac launch 1.15 s to 0.61 s |
| asks-3 | An agent's burst keeps one revision: no new `agent` revision while the newest is the same agent's and under 10 minutes old, locally and on the Worker; a human edit starts a new burst (owner; changes M8-12) | 100 appends left 100 revisions |
| asks-4 | Every iPhone sheet that can sit at a partial height is opaque, through one helper (owner; replaces rend-a-1) | Glass at a partial detent read as broken |
| asks-5 | A page session treats any of its own saves still in flight as its echo (fable-2-2) | Fast typing could briefly go back |
| sync-1 | A first sync can't get stuck: a failing batch reruns op by op, and the failing op is parked (`parked_op`) and retried; two pages for one day keep the day's own page, the other becomes a note | One bad entity stopped every new device. `results-soak.md` |
| sync-2 | One revision for one agent base, named by its text, on devices and the Worker | Duplicate "before the agent's edit" entries |
| parity-1 to 9 | The one-platform-only features are on both: subpages under the text on the Mac, undo for trash and moves, Duplicate, reading time, the collection page menu, New Page from an embed, New Task, the page menu everywhere, default font and width | `research/parity/results.md` |
| design-1 | No callouts: `> [!kind]` is a plain quote on every surface (owner) | The owner removed the feature |
| design-2 | Web links show their text with an `arrow.up.right` mark; a click or tap anywhere on a link's line opens it; option-click, arrows or a click beside it edit; the menu has Open, Edit and Copy Link (owner) | "do what standards do" |
| design-3 | Highlights are a marker stroke; pills and highlights on a line share its vertical extent; pills are padded equally from their ink; no decoration may overlap a neighbor (`-BitShow overlaps`) (owner) | The date chip under "@", the low bold highlight |
| design-4 | Never spellcheck what isn't prose (URLs, `blob:`, code, math, tags, dates, HTML) on the Mac; the iPhone can't filter by range | `research/design-review/review.md` |
| design-5 | Tasks is one line a task with a New Task row on both apps; link copy is a capsule with a toast; gallery cards redone with tighter rows | The owner's Tasks and link-copy notes |
| design-6 | Pinned pages lead Pages (Mac sidebar and iPhone Library) with the pin at the row's right edge, which unpins; long titles fade instead of ending in an ellipsis (owner) | `results-batch-a.md`, `results-batch-b.md` |
| design-7 | A sideways scroller hands a swipe to the page once vertical travel clearly dominates; momentum keeps its axis; one rule for both apps (owner) | `results-batch-a.md` |
| design-8 | Dates in cells and chips read as words (`ValueDates` in BitTextKit); one tag pill style everywhere | `results-batch-a.md`, `results-batch-b.md` |
| design-9 | Opening a 20,000-word note styles about 10 % slower (3 to 4 ms), accepted for the new marks | `review.md` section 3 |
| known | Three Mac render checks (`embedswitch`, `blockheights`, `blockviews`) fail on `perf` since the design-a merge; not investigated (the owner stopped testing) | `review.md` section 3 |

## 16. M1 plan (done)

Goal: both apps usable every day for local notes. No sync yet, but every write already goes through the outbox, so M2 only adds the network.

1. **Store (BitKit).**
   - GRDB 7 and SQLite in WAL mode: `page`, `outbox`, `revision`, `link`.
   - FTS5 with the trigram tokenizer, so Korean substring search works without a morphological analyzer.
   - Title derived from the first line.
   - A `Store` actor; `ValueObservation` feeds the UI.
   - Tests: title derivation, outbox written in the same transaction.
2. **Editor hardening.**
   - Full layout after open in idle chunks (M0-4).
   - Click or tap a checkbox to toggle the task.
   - Return continues lists and tasks; Tab / ⇧Tab indents.
   - ⌘B / ⌘I / ⌘K insert markdown.
   - Paste as plain text.
   - Links are clickable (`textView(_:clickedOn:)` / `UITextItem`).
   - Marker fade (120 ms).
   - Arrow keys skip collapsed markers (the Mac's hanging `## `, inline `**`) so the caret never seems stuck.
   - Then rerun the M0 benchmark suite.
3. **`[[` and `@` completion.**
   - Mac: a child panel with a stock `NSTableView` (recents first, fuzzy, "Create page…" row).
   - iPhone: the formatting bar (`inputAccessoryView`) turns into a suggestion strip.
   - Natural dates (`@today`, `@fri`, `@dec 3`) are written out as ISO.
4. **Mac shell.**
   - Real tree in the `NSOutlineView` (drag reorder, new page, rename, trash).
   - ⌘K quick open panel.
   - "Aa" `NSPopover` (font, width).
   - Page icon color and symbol picker (Q-P), from the row's context menu.
   - Backlinks at the end of the page, word count, multiple windows and restoration.
5. **iPhone shell.**
   - Library: Today row, Pinned, Recent cards, Pages tree.
   - Toolbar-integrated search that doubles as quick open.
   - Editor with the formatting bar and the "Aa" sheet; context menus and swipe actions on rows.
   - Page icon color and symbol sheet (Q-P).
6. **Daily notes.** UUIDv5 ids, the editable template, a "Due today" mirror of dated tasks.
7. **Export.** `.md` + front matter, one folder per page tree, zipped.

**Status: done.** Everything above shipped except slash commands (→ M3). Measurements and screenshots: [research/m1/results.md](research/m1/results.md).

On real devices (once `Config/Local.xcconfig` has the team) — **done in M1** on an iPhone 17 (see results §2): rerun the iPhone bench (scroll, caret, IME) with real Korean typing, real taps deep in the long note, and the Typst export (system fonts are read from `/System/Library/Fonts`; confirm that is readable on a device, not only the Simulator).

Carry-overs from M0 (run on an unlocked Mac): real 2-Set (and 3-Set, if you enable it) typing through the input method, real clicks deep in the long note, vsync frame pacing, and window-chrome screenshots. **Done in M1** (2-Set 8/8, clicks 31/31, 120 Hz with 0 dropped). 3-Set is still untested (not enabled).

### M1 follow-ups
- [x] **iPhone keyboard bar rework**: Link · Task · Bold · Indent (hold: Outdent) · Hide, floating over the text (M2-7).
- [x] **Mac popovers and search screens redesign**: Aa, icon picker, Open Quickly, completion, Trash (M2-1…M2-5).
- [x] iPhone: the "title pill appears twice" on link taps is gone (confirmed on your phone).
- [ ] iPhone: closing search (✕) still hitched on device. The results list no longer rebuilds during the dismiss animation; confirm on the phone, and profile if it persists.
- [x] Revision restore UI: File ▸ Revert To / ⋯ ▸ Revert To (M2-9).
- [ ] **Later (your note):** redesign how you go back and forth between daily notes (today ‹ › day stepping on both platforms).
- [ ] **Korean writing, the bigger items (your note; small ones done, M2-31):**
  - On-device spellcheck additions: a bundled list of commonly misspelled words (국립국어원's frequent misspellings: 며칠, 금세, 웬만하면, 되/돼, 안/않…) and a few safe spacing rules (할 수 있다, 것, 데, 만큼), shown as ordinary spelling underlines with fixes in the menu. The system checker (already on) only catches non-words.
  - Search that ignores spacing for Hangul (`할수있다` finds `할 수 있다`), and 초성 search in bodies, not just titles.
  - 원고지 매수 (200-character pages) in the Aa sheet, if wanted.
  - An online checker (부산대) only ever as an explicit command on a selection; it sends text to a third party.
- [x] Per-keystroke work: Latin was already at M0's level when measured side by side; skipping the caret check while composing saves ~0.5 ms on Korean (M2-8).
- [ ] Print: synthetic oblique for Hangul italics in Typst (screen has it, the SF print doesn't) — with M3 print themes.
- [ ] Try 3-Set (세벌식) once it's enabled.

## 17. M2 plan: sync (built; deploy pending)

**Status:** built, tested locally (Mac + iPhone Simulator against `wrangler dev`) and **deployed** at `bit.ij5.dev` with the Access application "bit sign-in" (M2-28). [Results](research/m2/results.md). Decision 1: no paid program, so no APNs (M2-13). Decision 2: ij5.dev is an OIDC provider (issuer `https://ij5.dev`, one client: Access).

Goal: edits on one device show up on the other within a couple of seconds, offline edits merge, nothing is lost. The store already writes every change to the outbox (M1-2), the editor already merges changes made elsewhere (M1-8), and the M0 server spike already sequences ops. M2 connects them.

**Before M2, two decisions from you:**
1. **Apple Developer Program.** The phone runs on a free profile: apps expire after 7 days, only 3 sideloaded apps fit (M1 had to remove "cs"), and **APNs (background push) is not available**. Join the program ($99/yr), or drop APNs from M2: sync on launch and foreground, plus background app refresh as best effort.
2. **ij5.dev identity provider** (§6): the issuer URL, a client id + secret for Cloudflare Access, and OIDC vs plain OAuth 2.

**Server (Worker + Vault DO), from the M0 spike:**
- Cloudflare Access in front (OIDC via ij5.dev); `/api/auth/device` mints device tokens (stored in the DO's SQLite, revocable); every request checks the token.
- Validate op shape and size. Keep a per-entity latest-state snapshot next to the log, so a new device bootstraps from the snapshot plus the tail, not the whole log.
- Compact the log behind the oldest device's ack.

**Client (BitKit `SyncEngine` actor):**
- **Send:** take unsent outbox rows in seq order, mark `sentAt`, push over the M0 `SyncSocket`, delete them on ack. On reconnect, resend in-flight rows (the server dedupes by opId).
- **Receive:** for each remote op, `HybridClock.receive`, then per-field LWW against `page.clocks`. The applying write does **not** create outbox ops.
- **Bodies (D3 B):** set `syncedBody` when our body op is acked and when a remote body is applied. When a remote body arrives while the page has an unsent body op, run `ParagraphMerge(base: syncedBody, local, remote)` with the newest HLC winning. The loser becomes a `Revision`, and the merged body becomes a new local op. The open editor picks it up through the existing `PageSession` merge (M1-8).
- **Tombstones:** `deleted: true` removes the page and its index rows.
- **Daily notes:** two offline devices create the same id. Merge their bodies with the daily template as the base (both started from it).
- **Transport:** WebSocket while in the foreground with backoff and `?since=lastSeq` on reconnect (`lastSeq` persisted in `meta`); `GET /ops?since=` on launch; silent APNs from the DO if decision 1 allows.
- **No UI** (§0.3): no spinners. Only Settings ▸ Devices (list, revoke, pair by QR later).

**Tests (sync and merge only, as agreed):** LWW apply per field; send/ack/resend state machine (idempotent); concurrent body edits merge with the loser kept as a revision; tombstone vs late edit; daily note created on two devices.

**PLAN changes M2 needs:** §4 should spell out the `syncedBody` rules and tombstones above. §5/§6 should get the token and snapshot endpoints. M2's milestone line drops R2 attachments (they come with images in M3).

## 18. M3 plan (proposed): tables, slash commands, print, math, images

Goal: the rest of the writing surface. Everything stays "text is text": the storage keeps the markdown.

1. **Slash commands** (first; tables and math use them):
   - `/table`, `/date`, `/math`, `/task`, `/heading`, `/quote`, `/code`, `/image`.
   - The same completion panel and strip as `[[`/`@` (M2-3): the Mac's menu-style panel, the iPhone's suggestion row.
2. **Tables (D8):**
   - **Spike first (1 day):** iOS 27's public `NSTextTable` under TextKit 2 on both platforms (does it fall back, can cells be edited). Expected: keep the plan.
   - **Mac:** pipe-table paragraphs collapse (`shouldEnumerate`) into one attachment hosting a stock `NSTableView`: column resize, header sort (`sort=` in the `{: }` line), Tab between cells, edits write back to the pipe text as normal storage edits. The 27 reuse policies keep the view alive.
   - **iPhone:** a read-only grid; a tap opens an edit sheet (a stock list per row).
   - With the caret inside the table on the Mac, the raw pipes show (the live-preview rule).
   - **Tests:** the pipe/attribute parser and the round trip.
3. **Print themes (§9):**
   - **Essay** and **Report** as Typst templates, with your examples in `research/archive/design-mockups/print-examples/` (still empty: please add a few).
   - The Hangul synthetic oblique in Typst (§16 follow-up).
   - Trim typst-assets (~55 MB per app).
4. **Math:** `$…$` / `$$…$$`. SwiftMath in attachment views on screen, Typst math in print. The markers hide like the others; the source shows around the caret.
5. **Images + R2 attachments:**
   - Paste or drop → SHA-256 → stored locally → uploaded to R2 through the Worker (`PUT /api/blobs/<sha>`, device token). Ops carry only `![](blob:<sha>)`.
   - iPhone downloads on demand (Q40). A gallery = consecutive images. PDFs are Quick Look chips.
   - **Server:** an R2 binding and a blob GC behind the snapshot (a blob no live body references).
6. **Sync follow-ups:**
   - Sync revisions as their own entity, so the losing version of a conflict is on every device (M2-17).
   - Silent APNs if you join the paid program.
   - QR pairing (§6 B).
7. **Exit:** tables on both platforms, print themes, math and images on device; benchmarks unchanged (typing p50 ≤ 3 ms, 0 height changes).

PLAN changes this needs: §3 lists slash commands as M3 (already in §8); D8 stays unless the spike says otherwise; §9 gets the theme specs once the examples exist; §5 gets the blob endpoints.

## 19. M4 plan (built): collections and share links

**Status:** built on branch `m4` and the server deployed; see §15e and [results](research/m4/results.md).

Goal: pages as a small database, and pages you can show to someone. Storage stays text: a child page's properties travel as page fields, never inside the body. **No read-only web view** (your call: cancelled).

1. **Properties (Q-E, D5).** A synced `props` field on pages (JSON object, per-key LWW: each key gets its own clock in `clocks`, so two devices editing different properties never collide). Types: text, number, date, select, multi-select, checkbox, url. Exported as YAML front matter (already the export format). How they show above the text is Q-E (below).
2. **Collections (D9).** A page of kind `collection` holds the schema (`[{key, name, type, options}]`) and its views (`[{type: table|list|gallery, sort, filter, visibleProps}]`), both synced fields. Its children are the rows.
   - **Table:** the M3 table look (booktabs, stock `NSTableView` on the Mac with sort and resize; the iPhone grid that scrolls sideways), one row per child page, a column per property; click a title to open the page.
   - **List:** a stock list with the title and 1–2 properties.
   - **Gallery:** cards with the first image of each page (the M3 blob thumbnails) or its first lines; `NSCollectionView` / `UICollectionView` compositional grid.
   - A collection can also show inside any page with ` ```bit-view collection=p:… view=gallery ``` ` (a block like the M3 tables).
   - Sorting/filtering in the view's toolbar (stock menus); no formulas, no relations (Q33).
3. **Share links (D12).** Aa ▸ Share: Off / Snapshot / Live. The device renders the page to HTML with the same parse (a new `HTMLRenderer`: the print templates' structure in CSS, math as SVG from the embedded Typst) **with its images** (your call: shared pages include images; their blobs are copied to a public, unguessable path under the share and removed with it) and uploads it: `PUT /api/share/<slug>`. The Worker serves `bit.ij5.dev/s/<slug>` publicly (`noindex`, no Access). Snapshot = upload once; Live = re-upload on save (debounced). Turning it off deletes it. The slug is random (22 chars).
4. **Server:** R2 prefix `share/` next to the blobs; the GC learns shares; `/api/health` lists `collections`, `shares`.
5. **iPhone tables, edit in place** (your todo): cell values are edited right in the grid, no sheet; tapping the header row opens the sheet for structure.
6. **Tests:** props per-key LWW across two devices; schema change vs. row edit; HTML renderer on the sample pages (structure, not pixels).

**Q-E decided: grid** (your call): a labeled two-column grid under the title, a row per property, hidden when the page has none. For reference, the options were: one quiet **line** (`Status: Draft · Due 2026-12-03 · #essay`, like a byline; click a value to edit; tidy, but long values truncate) or a labeled **grid** (two columns, a row per property: `Status | Draft`, `Due | 2026-12-03`, like Notion's property table; easier to scan and edit, but takes several lines on every page that has properties). Mockups in Design/components-mac.html suggest the line.

## 20. M5 plan (proposed): agent API

Goal: scripts and agents read and write your notes through a proper API (§7), never the raw database, and their edits sync like yours.

1. **Local (Mac):** a `bit` CLI and an MCP server inside the app bundle, talking to the running app over a Unix socket (falling back to read-only SQLite when the app isn't running). Tools: `search`, `read_page` (markdown + properties), `list_tree`, `create_page`, `update_page` (whole body or an append), `set_property`, `query_collection` (a view's sort/filter, as JSON rows), `append_daily`, `export`.
2. **Writes** go through the store (outbox, HLC), so an agent edit merges like a device edit. A per-agent device id in the op so revisions say who wrote it.
3. **Remote:** the same tools over HTTPS on the Worker, with an Access service token. The Worker can't merge bodies, so remote writes are ops an app applies; reads come from the snapshot (bodies as stored).
4. **Safety:** read-only by default per token; write scopes per tool; every agent write keeps a revision ("agent") so Revert To undoes it.
5. **M4 follow-ups:** the quiet-machine typing benchmark; the Mac table at 500 rows (p99 ~9 ms: try view recycling for token fields, or a drawn grid for read-only cells); NSCollectionView gallery opening at 500 rows (~540 ms); manual order for loose-page properties; your device checks (collections, share sheet, table edit in place); reinstall on your iPhone (the free profile expires about 2026-12-06).
6. **UX pass on collections, both apps (your todo):**
   - The cursor: hovering a collection's title ("Bookshelf"), its toolbar (view switcher, Sort, Filter, New) or anything laid over the text shows the I-beam. Overlays (collection panes, `bit-view` blocks, the properties grid, tables) need their own cursor rects (arrow; pointing hand on clickable titles and links).
   - Hit targets: obvious places don't respond (e.g. a card's empty area, a row outside its title, the space around toolbar items, a `bit-view` block's title). Every visible control and row should take the click or tap it looks like it takes.
   - Photos that are still loading (not downloaded or decoded yet) show a real skeleton: a quiet static placeholder at the image's final size and shape (the gallery's 4:3 cells, a single image at its own aspect from the stored pixel size), in the editor, galleries, collection cards and embeds. **No shimmer** or other animation (your note). The image fades in once over it when it arrives, without moving the text.
   - "Due today" in daily notes uses round radio-style circles on iPhone: use checkboxes, the same square box the editor draws for `- [ ]` (your note). Check the Mac footer matches too.
   - Then the same audit for the rest of the M4 surfaces (properties grid, embeds, share sheet) on Mac and iPhone.
7. **Polish from *Best-in-Class iOS App* (Jordan Morgan; your PDF `best-in-class-ios-58.pdf` in the repo root, local only, not committed).** Read the chapters below (PDF page numbers), write a short digest of what applies in `research/archive/brainstorm/best-in-class.md`, then apply what fits. Skip Book One (accessibility, your call), onboarding, in-app purchases, App Clips, CloudKit.
   - *Design (Book Two):* Navigation p449, Bars p468, Modality p491, Feedback p504, Color p519, Copy p540, Playfulness p550, Gestures p562, Device Considerations p571, Feeling at Home p584, Keep or Cut p596.
   - *User experience (Book Three):* Launch Time p626, Scrolling Performance p652, Quick Look p674, Search p705, Loading States p721, State Restoration p735, Micro Animations p790, Haptics p801, Undo and Redo p811, Context Menus p830, Reloading Data and empty views p855, Hardware Keyboards p876, Text that Works p923, SF Symbols p944, Getting Data In and Out p967, Your App's Website and Open Graph p998 (share pages).
   - *Frameworks (Book Four):* AirPrint p1030, Dark Mode p1101, Drag and Drop p1114, Multiple Windows p1204, Siri Shortcuts p1290, Share and Action Extensions p1307, Spotlight p1324, Quick Actions p1337, VisionKit p1355.

   The general note stays: look at what the best iPhone apps do (Things 3, Craft, Bear, Notes, Reminders, Photos, Books, Linear, Flighty…) for the surfaces bit has (library, editor, collections, sheets, menus, empty states, motion) and apply what fits bit's quiet, native style. Your constraints: Apple's standard sizes for most things (HIG point sizes, 44 pt targets, system text styles at their default size), **no** accessibility or Dynamic Type work.
8. **Tests:** CLI/MCP round trips against a scratch store; a remote write applied once on two devices.

## 21. Backlog from the comparison (your list, 2026-11-29)

Numbers are section-item of the comparison (in this session's conversation). **Done now:** 2-1/11-1 (rows out of the tree), 2-10 (dated rows in Due today), 3-4 (properties in search), 4-3 (aliases in `[[`), 5-2 (overdue), 6-3 (iPhone Find), 9-1 (backups; not deployed yet), 10-1 (links between shares), 10-2 (basic link-preview tags; the image and favicon wait for branding), 10-3 (iPhone uploads Live shares before sleeping), 13-2 (CSV). The rest, grouped into milestones (order confirmed: M5, M6, M7, then the agent API):

**M5 · Daily driver: tasks, journal, properties**
- **5-1 Journal stream:** every day in one scroll, newest first, each day editable in place (both apps); the day stepping stays for keyboard users.
- **5-3 Tasks view:** all open tasks and dated rows in one place, grouped Overdue / Today / Upcoming / No date (Mac sidebar item, iPhone Library row).
- **5-4 Recurrence:** proposed syntax `@2026-12-01 every week` (or `every mon`, `every month`); checking it writes the next date into the same line.
- **2-3 Calendar view** for collections (weeks start per Settings ▸ Journal, M4-26): rows on a month grid by a date property (the Journal's month grid on iPhone); tap a day to add a row dated that day.
- **3-1 Property registry:** names and types across the vault (from loose pages and schemas), name autocomplete in Add Property, shared options for a select of the same name.
- **3-2 Manual order** for a loose page's properties (a synced `propOrder` field); drag in the grid.
- **4-1 Unlinked mentions** in the footer, each with Link.
- **12-1 iPhone Library (your call):** a page with children opens a screen listing them (the page itself as the first row), and the chevron still expands in place. These lists use bit's own look: the text's dotted list (bullets, the editor's type), not a UIKit list.

**M6 · Collections 2**
- **2-4 Group by** a select, multi-select or checkbox (sections in all three views).
- **2-5 Filters:** text contains / is; dates relative (today, this week, past, next 7 days, overdue); numbers compare; All / Any.
- **2-6 Named views:** more than one view of a kind, rename, duplicate, delete; tabs scroll when there are more than three.
- **2-7 Row templates:** one template page per collection; New starts from it.
- **2-8 Page-link property:** values are `[[Title|p:id]]` links (in backlinks), no rollups.
- **2-9 Editable embeds on iPhone:** the collection screen's row cells inside a `bit-view` block.
- **3-3 Tags property:** a `Tags` multi-select merged with inline `#tags` (search and a tags list).
- **3-5 Front matter import:** YAML front matter becomes properties when markdown comes in (paste a file, import, the agent API).
- **8-3 Saved searches:** a search kept as a sidebar item (a smart view).

**M7 · Editor and links**
- **4-2 / 11-4 Heading links and previews:** `[[Page#Heading]]` with completion after `#`; on the Mac a hover popover with the linked page's start.
- **6-4 Image width and caption** (M4-21): drag a corner to resize; a caption line under the image; print and share pages follow.
- **6-5 Reorder a gallery** by drag (and drag an image between galleries).
- **11-2 Split view on the Mac:** two pages side by side in one window.
- **9-2 Revision diff:** Revert To shows what changed (paragraph diff, the merge already computes it).
- **10-2 Link previews, final:** an Open Graph image and a favicon once bit has its branding.
- **6-6 UX pass** (§20.6) and **iOS polish** (§20.7) run alongside.

**Then M8 · Agent API** (§20). It is also how notes come over from Obsidian and Notion: no built-in importer (your call); an agent migrates what you want through the API. So the API needs bulk create with properties, front matter in (3-5), links resolved to `[[Title|p:id]]`, attachments as blobs, and a dry run.

**M9 · Nearby (D15)**: the same op protocol peer to peer over Network.framework + Bonjour (AWDL), so the Mac and the iPhone sync with no internet and no server round trip; presence signals on the same channel ("Mac is near": continue there; a quick capture on the phone shows on the Mac at once); Handoff of the open page (`NSUserActivity`, page id only). The server stays the source of truth for devices that aren't near.
