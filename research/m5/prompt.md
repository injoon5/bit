# Prompt for the M5 session

Paste everything below the line into a new session in `~/Desktop/bit`.

---

Continue bit (my notes app, iPhone + Mac). M4 is done on branch `m4`. Read these first: `PLAN.md` §15e (decisions M4-1…M4-23), §20 (M5 notes, incl. §20.6 UX pass and §20.7 the best-in-class book), §21 (the backlog from my list, grouped into milestones), `research/m4/results.md`, `tools/README.md`, and your memory files.

## Ground rules (unchanged)

- **Native only.** AppKit on the Mac, UIKit on the iPhone. No Catalyst, no SwiftUI except Settings, no web views anywhere in the app. The minimum is iOS/macOS 27. Swift 6 strict concurrency.
- **Project and git.** Use XcodeGen and don't commit the .xcodeproj. Branch `m5` from `m4`, commit in chunks, **don't push**. Never `git add -A` blindly: big local files live in the repo root (the book PDF is ignored now, check anyway).
- **Tests** only for parser, merge, sync, store and renderer logic: few and meaningful. A new test must fail without its fix.
- **Product principles.** Text is text: storage stays markdown, and properties travel as page fields. Sync stays invisible.
- **Design.** Apple's standard sizes for most things; **no** accessibility or Dynamic Type work. No middle dots (·) in UI text. Stock components unless really needed.
- **Subagents.** You may use up to 2 subagents at a time, both on Opus (e.g. one reads and digests the best-in-class book while you build; one audits a surface or drives the Simulator). Give each a complete brief, review what they return, and keep commits your own.
- **Work autonomously.** Ask me only for real product/design decisions or credentials, and record decisions in PLAN §15f as M5-n. When I send feedback mid-session: fix it, commit, and tell me in one short message.
- **Server and data:**
  - Deploying the Worker needs my OK each time.
  - Never set DEV_AUTH in production.
  - My wrangler login has no Access permissions; Access changes go through the browser after I log in.
  - Use scratch stores and a `wrangler dev` scratch vault, never my notes. My real iPhone is signed in to bit.ij5.dev with real notes.
- **Don't steal focus.** Use `-BitBackground YES` and avoid `open -n` and menu clicks unless needed. Never post HID events while I'm typing.
- **Simulator.** Use the T3 device tools on the iPhone 17 Simulator. Take over a stale agent-device session; don't create another Simulator.

## Part 1: follow-ups

1. **Ask me** what I decided on (if I haven't said): deploying the R2 backups (9-1, built and tested on `wrangler dev`, not deployed); scrubbing the book PDF out of `m4`'s history (it went into commit 368b64a by accident; 98 MB, never pushed); the milestone order in §21 (daily driver, then collections 2, then editor and links, then the agent API).
2. **UX pass (PLAN §20.6):** the I-beam over collection titles, toolbars and every overlay on the text (tables, embeds, the properties grid); clicks and taps that don't land on obvious targets. Both apps.
3. **Best-in-class pass (PLAN §20.7):** read the listed chapters of `best-in-class-ios-58.pdf` (PDFKit text works; there is no poppler), write `research/m5/best-in-class.md` (what applies to bit, per surface), apply the small things, put the big ones in the plan.
4. **Reinstall on my iPhone** before the free profile expires (about 2026-12-06); it may be locked, retry.
5. **Quiet-machine typing benchmark** (`tools/bench-typing.sh`, Simulator and other apps closed; budget p50 ≤ 3 ms).

## Part 2: M5, the daily driver (PLAN §21)

1. **Journal stream** (5-1): every day in one scroll, newest first, editable in place, both apps.
2. **Tasks view** (5-3): open tasks and dated collection rows (M4-19), grouped Overdue / Today / Upcoming / No date.
3. **Recurrence** (5-4): proposed `@2026-12-01 every week`; ask me before building if you'd change the syntax.
4. **Calendar view** for collections (2-3).
5. **Property registry** (3-1) and **manual order** for loose-page properties (3-2).
6. **Unlinked mentions** in the footer (4-1).
7. **iPhone Library** (12-1, my call): a page with children opens a screen listing them, and the chevron still expands in place; these lists use bit's dotted-list look (the editor's bullets and type), not a UIKit list.
8. **Tests:** journal/tasks queries in the store, recurrence (next date), the registry; each fails without its fix.

## Report back

- screenshots (Mac and iPhone, light and dark where it matters);
- Part 1 results (incl. the best-in-class digest);
- M5 before/after;
- benchmarks against M4 (typing, scroll, a 500-row collection, a year of journal);
- app size;
- risks;
- decisions M5-n;
- design changes and why;
- the next milestone's plan.
