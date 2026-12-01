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
- **Work autonomously.** Ask me only for real product/design decisions or credentials, and record decisions in PLAN §15f as M5-n. When I send feedback mid-session: fix it, commit, and tell me in one short message.
- **Server and data:**
  - Deploying the Worker needs my OK each time.
  - Never set DEV_AUTH in production.
  - My wrangler login has no Access permissions; Access changes go through the browser after I log in.
  - Use scratch stores and a `wrangler dev` scratch vault, never my notes. My real iPhone is signed in to bit.ij5.dev with real notes.
- **Don't steal focus.** Use `-BitBackground YES` and avoid `open -n` and menu clicks unless needed. Never post HID events while I'm typing.
- **Simulator.** Use the T3 device tools on the iPhone 17 Simulator. Take over a stale agent-device session; don't create another Simulator.

## Team: you plus subagents

- **Opus (high effort): at most 2 at a time.** Only they may write code. Brief each one completely (goal, files, decisions that apply, how to verify, what to report), and review what they return before merging.
- **Sonnet: small tasks that are not coding.** Reading and digesting the book, searching the code, reviewing screenshots against the design notes, running benchmarks and collecting numbers. Never edits code.
- **Worktrees.** Each Opus subagent works in its own git worktree (`isolation: "worktree"`) on its own branch (`m5-a`, `m5-b`). You merge their branches into `m5`, and only you commit on `m5`. Two gitignored things don't come with a worktree; link them in first:
  - `Packages/TypstKit/BitTypstFFI.xcframework` (rebuilding takes minutes);
  - `Config/Local.xcconfig` (the signing team).
  Each worktree builds into its own `build/` folder, so builds don't collide.
- **Locks file: `~/Desktop/bit/.agents/locks.txt`** (gitignored; create it). One line per claim, `resource | who | since (HH:MM) | note`. Claim before you use a shared thing, and delete your line when you're done; a line older than 30 minutes can be taken over. Shared things:
  - `simulator` (the one iPhone 17 Simulator and its agent-device session);
  - `mac-app` (a running bit.app: `tools/shot.sh` captures every bit window, so two at once ruins screenshots);
  - `wrangler-8787` (`wrangler dev` on port 8787, with its scratch vault);
  - `iphone` (installs on my real phone);
  - `bench` (benchmarks need the machine quiet: nothing else may run during one).
- **How to split M5:**
  - **You (main):** first the BitKit side every UI needs: the store queries and models for the journal stream, the Tasks view (overdue, today, upcoming, no date, with dated rows), recurrence (next date on check), the property registry, manual property order and unlinked mentions, with their tests. Commit that on `m5` early, so the subagents branch from it. Then the Mac journal stream and the Mac Tasks view, merging, the final checks and the report.
  - **Opus A (iPhone UI, owns `simulator` most of the time):** the iPhone journal stream, the Tasks view, the Library drill-in with bit's dotted-list look (12-1), and the calendar view on iPhone.
  - **Opus B (Mac UI and the UX pass):** the calendar view on Mac, the manual property order and registry UI on both apps, then the UX pass (§20.6: cursors, hit targets) on both apps. Takes `simulator` from A through the locks file when it needs it.
  - **Sonnet:** the best-in-class digest (§20.7; write `research/archive/brainstorm/best-in-class.md`, which you then apply), screenshot reviews, benchmark runs (holding `bench`).
  - While the subagents build UI, you keep working too (the Mac pieces above). Don't wait idle on them.

## Part 1: follow-ups

1. **Already decided** (M4-28): backups are deployed (check one exists in R2 after a day of use, via `/api/stats` with a device token on a scratch vault, or ask me); the book PDF is out of `m4`; the order is M5 → M6 → M7 → M8; no importer (agents migrate my Obsidian and Notion notes through the M8 API).
2. **UX pass (PLAN §20.6):** the I-beam over collection titles, toolbars and every overlay on the text (tables, embeds, the properties grid); clicks and taps that don't land on obvious targets. Both apps.
3. **Best-in-class pass (PLAN §20.7):** read the listed chapters of `best-in-class-ios-58.pdf` (PDFKit text works; there is no poppler), write `research/archive/brainstorm/best-in-class.md` (what applies to bit, per surface), apply the small things, put the big ones in the plan.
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
