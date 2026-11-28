# bit — personal notes app plan (draft 1)

> Personal software for one person (you). Never a product. Installed from Xcode only.
> Draft 1 includes your answers. Where you didn't pick, I took my recommendation and marked it **(default)**. Change anything by saying so.
> Mockups: [Design/ios-home.html](Design/ios-home.html) · [Design/mac-directions.html](Design/mac-directions.html)

---

## 0. Principles

1. **Native.** UIKit on iPhone, AppKit on Mac. No Catalyst, no web views in the editor. iOS / macOS 26+, Liquid Glass, follow the HIG, prefer system components.
2. **Text is text.** A page is one markdown string. No blocks.
3. **Invisible sync.** Things Cloud is the model. No spinners, no "last synced", no conflict dialogs. A delay of a couple of seconds is fine.
4. **Never lose a keystroke.** Paragraph-level 3-way merge. When that's impossible, the losing version goes into history.
5. **Data can leave.** One-click export to `.md` + front matter. Agents get a proper API instead of raw files.
6. **Small on purpose.** No plugins, templates, relations, widgets, Spotlight, Shortcuts or AI.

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
| D8 | Tables | GFM pipe table + `{: …}` attribute line, custom grid view. Typed columns + sort (Q30), no formulas **(default)** |
| D9 | Database | Collections = page whose children share a schema. Views: **table, list, gallery** (Q32). No relations (Q33) **(default)** |
| D10 | Print | Typst embedded via Rust, A4 **(default)** |
| D11 | Shared core | Swift package for everything; Rust only for Typst **(default)** |
| D12 | Share mode | **Per page setting:** Off / Snapshot / Live (in the page's Aa popover) |
| D13 | Encryption | **A** — TLS only |
| D14 | Auth | **B + C** — see §6 |
| D15 | Nearby | Handoff + Network.framework P2P sync + presence signals (Q41) **(default)**; scheduled late |
| D16 | Build tool | XcodeGen (simple YAML, easy for me to edit headless) |
| D17 | Daily notes | One page per day; **editable** daily template (Q21); tasks with a date show up in that day's note (Q20 b) |
| D18 | Visual direction | **Open** — pick from the Mac mockup |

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
  icon          emoji | SF Symbol name | nil         (Q27)
  props         [key: Value]     (typed: text, number, date, select, multi-select, checkbox, url)
  settings      { font: sf|ny, width: narrow|standard|wide, share: off|snapshot|live }
  pinned        Bool              (Q24)
  createdAt, updatedAt, trashedAt?      (trash, 30 days — Q26)
  clocks        [field: HLC]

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
| Math | `$…$`, `$$…$$` (Q22) | native rendering via SwiftMath; Typst for print; KaTeX on share pages |
| Table attrs | `{: widths=2,1,1 align=l,c,r sort=2d}` on the line after a table | |
| Collection view | ` ```bit-view collection=p:… view=gallery ``` ` | |
| Footnote | `[^1]` | |

Images resize inline. Galleries = consecutive images. PDFs show as file chips that open Quick Look (Q16). Headings fold (Q18). A minimal outline appears only on long pages, as a quiet button in the toolbar (Q19).

**Formatting bar on iPhone (Q10):** only things that are hard to type on a phone keyboard: `[[` link · `@` date · task · indent / outdent · table · image · math · undo. ⌘B / ⌘I / ⌘K insert markdown on both platforms. Slash commands (`/table`, `/date`, `/math`) too (Q11).

---

## 4. Sync engine

Same design as draft 0, now final:
- Every change is written to the local DB **and** to an `outbox` table in the same SQLite transaction. The UI never waits.
- An op is `{opId, entity, id, fields, hlc}`; HLC is a hybrid logical clock. Per-field last-write-wins, like Things Cloud's per-property history.
- **Body merge (D3 B):** each device stores `syncedBody` (the last body both sides agreed on). When a remote body arrives and the local body has unsent edits: run a 3-way merge per paragraph (base = `syncedBody`). If both sides changed the *same* paragraph, the newest HLC wins and the other version is saved as a `Revision`.
- The Durable Object "Vault" assigns `seq`, appends to its SQLite log, broadcasts over WebSockets (hibernation API) and keeps a snapshot for new devices. It never merges.
- Foreground: WebSocket. Launch / foreground: `GET /ops?since=`. Background iPhone: silent APNs push from the DO.
- Attachments: content-addressed by SHA-256 → R2.
- **P2P (late milestone):** the same op protocol over Network.framework + Bonjour peer-to-peer (AWDL), so Mac and iPhone sync with no internet. **Signals** ride the same channel: e.g. "Mac is near" shows a chip on the iPhone to continue there, and a quick capture on the phone appears on the Mac instantly.

---

## 5. Server (Cloudflare)

Domain: **`bit.ij5.dev`** (default; tell me if you'd rather use injoon5.com)
- `bit.ij5.dev/api/*` — sync API + WebSocket (Worker → Durable Object)
- `bit.ij5.dev/s/<slug>` — share pages (public, `noindex`)
- `bit.ij5.dev/` — **read-only web view** of all your pages, behind Cloudflare Access (Q59)

**Rendering:** apps render HTML **on device** with the same renderer used for export, then upload it together with the ops. The Worker only serves stored HTML; it never parses markdown. This one decision powers share pages (snapshot or live) and the read-only web view.

---

## 6. Auth (D14: B + C)

- **Cloudflare Access** guards `bit.ij5.dev`, with **GitHub** as the identity provider. The policy allows only your GitHub account.
- **First device:** the app opens `ASWebAuthenticationSession` → Access login with GitHub → `/api/auth/device` (the Worker checks the `Cf-Access-Jwt-Assertion`) → mints a long-lived **device token** → redirects to `bit://auth?token=…` → stored in the Keychain.
- **More devices:** sign in the same way, **or** pair by QR code from a signed-in device (B). The QR carries a one-time code that the Worker exchanges for a new device token.
- **Agents / scripts:** **Access service tokens** (C) with a scoped API (read pages, write pages, append to the daily note).
- Revoke any device from Settings → Devices.

---

## 7. Agent access (Q6, Q38)

- **Local (Mac):** the Mac app ships a small `bit` CLI and an **MCP server** that talk to the running app over a Unix socket. If the app isn't running, they open the SQLite DB directly (WAL mode makes this safe). Tools: `search`, `read_page`, `list_tree`, `create_page`, `update_page`, `append_daily`, `export`.
  Writes go through the normal store → outbox, so agent edits sync like your own.
- **Remote:** the same tools over HTTPS on the Worker, using an Access service token.
- Migration from Obsidian is not built in. An agent can do it later through this API.

---

## 8. Editor

TextKit 2 on both platforms (NSTextView / UITextView). An incremental parser in BitKit produces attribute runs and hidden-marker ranges. Inline views (link tokens, date chips, images, tables, math, collection views) use `NSTextAttachmentViewProvider`. Korean IME (marked text) correctness is a first-class test case (Q5).

**Fonts (Q46):** SF Pro or New York per page. Korean fallback: **Apple SD Gothic Neo** for SF Pro. For New York either **AppleMyungjo** (serif, matches) or SD Gothic Neo (calmer). → Q-K below. Code: SF Mono.

**Tables:** a quiet custom grid (hairline rows, no outer box, as in the mockup). Tab / Shift-Tab between cells, drag column edges, paste from Numbers, click a header to sort typed columns. On iPhone, editing happens in a sheet.

---

## 9. Print (Q43)

Typst, A4, themes first: **Essay** and **Report**. Content only (Q44).
→ **I need your examples:** the project folder has none yet. Drop them into `Design/print-examples/` (PDFs or photos are fine).

---

## 10. Design

- Follow the system appearance (Q45). Embrace Liquid Glass in the chrome; keep the editor surface flat and quiet (Q49).
- "A little whimsy, Apple-style" (Q48): spring physics on checkboxes and disclosure, a satisfying task tick, a soft "today" transition. Nothing bouncy in the editor.
- iPhone: standard toolbar buttons, no Magic Plus (Q47). Share extension only (Q54).
- Mac: no global hotkey or menu bar extra (Q53). Full menus and shortcuts, ⌘K quick open, multiple windows.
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

Git: one `main` branch plus a short-lived branch per milestone (Q61). Tests only for the parser, the merge and the sync (Q62).

---

## 12. Milestones

| # | Goal |
|---|---|
| P | **Prototypes (now).** HTML mockups → you pick → I make a second round of variants of your picks |
| M0 | Spikes: TextKit 2 live-preview editor (Korean IME, 20k words), Typst → PDF on iOS, DO WebSocket echo |
| M1 | Mac + iPhone, local only: tree, daily notes, links + completion, backlinks, search, per-page settings, export |
| M2 | Sync: outbox, DO, WebSocket, APNs, R2 attachments, revisions, 3-way merge, Access + device tokens |
| M3 | Tables + print (Typst Essay / Report) + math |
| M4 | Collections (table / list / gallery) + share links + read-only web view |
| M5 | Agent API (CLI + MCP, remote) |
| M6 | P2P sync + signals, Handoff, motion polish, iPad pass |

---

## 13. Open questions (round 2)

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
- **Q-M.** Print examples → `Design/print-examples/`.
