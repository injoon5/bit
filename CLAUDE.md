# bit: agent notes

## Work
- Checks: tools/check.sh. After a fix: tools/test-changed.sh, then hand back.
- Test data: -BitFixture YES on a scratch -BitDatabase; titles in Fixture.Titles. Never the real store. Launch commands: README. A scratch Mac app shares the real app's defaults: leave them as found.
- At most two builds/test runs at once; PeerFuzz alone. Quit Simulator, apps, wrangler after.
- Search with `rg`, `rg --files`; a hook blocks grep and find.
- No cross-session notes file; `.agents/` is local scratch.
- Screenshot feedback: state the change in one line before editing, and retake the same shot after.
- Subtle motion (caret, hover, flicker): record (`xcrun simctl io booted recordVideo`, `screencapture -v`), run `node ~/.agents/skills/contact-sheet/scripts/contact_sheet.mjs clip.mov -o out`, read report.md, then diffs; caret-sized: `--threshold 0.01`.
- Reviews list only defects a failing test or screenshot shows.
- AppKit/UIKit subclasses: `override`s keep the base's access; `init(coder:)` stays `@MainActor`.

## Rulings
- One owner's project, used by others on their own devices and servers. No AI, Writing Tools, widgets, Spotlight, Shortcuts or push. No callouts: `> [!tip]` is a plain quote.
- A losing edit becomes a revision. Fields: last-write-wins by hybrid clock; bodies merge per paragraph; a delete is a floor in any order. The server never parses markdown.
- Storage is the markdown; line one is the title. Editor: TextKit 2 only (no `layoutManager`, `NSTextTable`); never restyle during marked (Korean IME) text.
- No Catalyst. Stock controls and sizes; no a11y or Dynamic Type work. Vermilion only in icon, wordmark, share pages, stickers; Debug builds use the blue d icon.

## Simulators

Always slim a simulator with simslim before using it (`~/go/bin/simslim on <udid> --except photos`; it isn't on PATH). Use the existing iPhone 17. Never create a second one.

## iPhone UI edits: hot reload (Simulator only)

1. `tools/hotreload/run.sh [launch args]` builds and launches bit with hot reload, e.g. `run.sh -BitDatabase hr.sqlite -BitFixture YES`.
2. After each save, run `tools/hotreload/wait.py <file.swift>`. It exits 0 once the change is live, so take the screenshot then. A reload usually takes 1–2 s; the first one after each launch takes about 6 s. Exit 1 prints `file:line:col: error` lines. Exit 2 is a timeout and prints a hint.
3. Only files in this worktree are watched. Events go to `build/hotreload/events.jsonl` and app output to `build/hotreload/app.log`.

What hot-reloads: layout, styling, colours, fonts and method or function bodies. New code runs from its next call. Visible screens re-lay out and redraw. Code that already ran (`viewDidLoad`, `init`) only reruns when you reopen the screen. A screen with its own cache can conform to `HotReloadable` (Apps/iOS/HotReload.swift).

What needs `run.sh` again:
- stored properties, enum cases and function signatures
- generics
- assets, Info.plist and project.yml
- Package.swift
- macros
- anything run once at launch

Before calling work done, always do a normal build. Hot reload isn't verification for a PR.
