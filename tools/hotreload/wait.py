#!/usr/bin/env python3
"""wait.py <file.swift> [timeout seconds, default 20]

Blocks until hot reload (tools/hotreload/run.sh) logs a reload of <file> that
started after the file was last saved.
  exit 0  reloaded (prints the time)
  1       compile failed (prints file:line:col: error lines)
  2       timed out (prints a hint)
"""
import json, os, subprocess, sys, time

if len(sys.argv) < 2:
    sys.exit(__doc__)
path = os.path.abspath(sys.argv[1])
timeout = float(sys.argv[2]) if len(sys.argv) > 2 else 20
root = subprocess.run(["git", "-C", os.path.dirname(os.path.abspath(__file__)), "rev-parse", "--show-toplevel"],
                      capture_output=True, text=True, check=True).stdout.strip()
log = os.path.join(root, "build/hotreload/events.jsonl")
name = os.path.basename(path)
saved = os.stat(path).st_mtime - 0.05


def events():
    try:
        with open(log) as f:
            for line in f:
                try:
                    yield json.loads(line)
                except ValueError:
                    pass
    except FileNotFoundError:
        return


deadline = time.time() + timeout
compiling = False
while time.time() < deadline:
    for e in events():
        if e.get("t", 0) < saved or e.get("file") != name:
            continue
        kind = e.get("event")
        if kind == "compiling":
            compiling = True
        elif kind == "reloaded":
            print(f"reloaded {name} in {e.get('ms')} ms (compile {e.get('compileMs')} ms)")
            sys.exit(0)
        elif kind == "failed":
            print("\n".join(e.get("errors") or ["compilation failed"]))
            sys.exit(1)
    time.sleep(0.05)

if not path.startswith(root + "/"):
    hint = f"{path} is outside this worktree ({root}); only files in it are watched"
elif not any(e.get("event") == "ready" for e in events()):
    hint = "hot reload isn't running: start it with tools/hotreload/run.sh"
elif compiling:
    hint = f"{name} is still compiling; wait again"
else:
    hint = (f"no reload of {name}: is it in the iPhone app (Apps/iOS, Apps/Shared, a package)? "
            "Did the save change it? If the app relaunched or crashed, rerun tools/hotreload/run.sh")
print(f"timeout: {hint}")
sys.exit(2)
