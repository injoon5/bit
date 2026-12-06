# bit: agent notes

## Simulators

Always slim a simulator with simslim before using it (`~/go/bin/simslim on <udid> --except photos`; it isn't on PATH). Use the existing iPhone 17. Never create a second one.

## iPhone UI edits: hot reload (Simulator only)

1. `tools/hotreload/run.sh [launch args]` builds and launches bit with hot reload, e.g. `run.sh -BitDatabase hr.sqlite -BitSeed YES`.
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
