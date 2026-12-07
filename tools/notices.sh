#!/bin/bash
# Regenerates Apps/Shared/ThirdPartyNotices.txt: every third-party component in the Mac and iPhone apps (fonts,
# Swift packages, Typst's Rust crates and the Rust standard library) with its version, SPDX license and full license text.
# Usage: tools/notices.sh [--check]   (--check: exit 1 if the file is out of date; writes nothing)
#
# Sources. Rust: `cargo metadata --locked` on Packages/TypstKit/rust for the three Apple targets, normal dependencies
# only (no build- or dev-dependencies, and no proc-macro crates, which run in the compiler and aren't linked); the
# license files come from each crate's package in ~/.cargo/registry. A crate that ships no license file gets the
# standard text (tools/licenses/) of a license its SPDX expression offers. Swift packages: the pins in
# Packages/*/Package.resolved plus Sparkle's exactVersion in project.yml; their license files are fetched once from
# GitHub at the pinned revision into build/notices/. Fonts: the files bundled under Packages/BitTextKit and Apps/Shared.
# Components that share an identical license text share one copy of it.
set -euo pipefail
case "${1:-}" in -h|--help) sed -n '2,4p' "$0" | cut -c3-; exit 0;; esac
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
OUT=Apps/Shared/ThirdPartyNotices.txt
CHECK=0; [ "${1:-}" = --check ] && CHECK=1

META=$(mktemp -t bit-notices)
trap 'rm -f "$META" "$META.txt"' EXIT
TARGETS=(--filter-platform aarch64-apple-darwin --filter-platform aarch64-apple-ios --filter-platform aarch64-apple-ios-sim)
# Offline first; cargo downloads the locked crates into its cache only when one is missing.
cargo metadata --manifest-path Packages/TypstKit/rust/Cargo.toml --format-version 1 --locked --offline "${TARGETS[@]}" \
  >"$META" 2>/dev/null ||
  cargo metadata --manifest-path Packages/TypstKit/rust/Cargo.toml --format-version 1 --locked "${TARGETS[@]}" >"$META"
SYSROOT=$(rustc --print sysroot)
RUSTC=$(rustc --version | awk '{print $2}')

python3 -I - "$META" "$SYSROOT" "$RUSTC" "$META.txt" "$CHECK" <<'PY'
import json, os, re, struct, sys, urllib.request, glob

meta_path, sysroot, rustc, out_path, check = sys.argv[1:6]
LICENSE_FILE = re.compile(r'(?i)^(licen[cs]e|copying|unlicense|notice|copyright)')
STANDARD = {"Apache-2.0": "tools/licenses/Apache-2.0.txt", "CC0-1.0": "tools/licenses/CC0-1.0.txt"}

def read(path):
    raw = open(path, 'rb').read()
    try:
        text = raw.decode('utf-8-sig')
    except UnicodeDecodeError:
        text = raw.decode('latin-1')
    lines = [l.rstrip() for l in text.replace('\r\n', '\n').replace('\r', '\n').split('\n')]
    return '\n'.join(lines).strip('\n')

# component: {name, version, spdx, kind, texts: [(label, text)], note}
components = []

# Fonts: (name, version file, SPDX, license files).
FONT_DIR = "Packages/BitTextKit/Sources/BitTextKit/Resources/Fonts"
FONTS = [
    ("Allo", "Apps/Shared/Fonts/AlloVariable.ttf", "OFL-1.1", ["Apps/Shared/Fonts/Allo-OFL.txt"]),
    ("Nanum Myeongjo", f"{FONT_DIR}/NanumMyeongjo-Regular.ttf", "OFL-1.1", [f"{FONT_DIR}/NanumMyeongjo-OFL.txt"]),
    ("Noto Serif KR", f"{FONT_DIR}/NotoSerifKR-Medium.otf", "OFL-1.1", [f"{FONT_DIR}/NotoSerifKR-OFL.txt"]),
    ("Pretendard", f"{FONT_DIR}/Pretendard-Regular.otf", "OFL-1.1", [f"{FONT_DIR}/Pretendard-OFL.txt"]),
    ("New Computer Modern 10 Regular", f"{FONT_DIR}/NewCM10-Regular.otf",
     "GPL-3.0-or-later WITH Font-exception-2.0", [f"{FONT_DIR}/NewComputerModern-DejaVu-NOTICE.txt"]),
    ("New Computer Modern 10 Bold, Italic, Bold Italic", f"{FONT_DIR}/NewCM10-Bold.otf",
     "LicenseRef-GUST-Font-License-1.0", [f"{FONT_DIR}/NewComputerModern-DejaVu-NOTICE.txt"]),
    ("New Computer Modern Math", f"{FONT_DIR}/NewCMMath-Regular.otf",
     "LicenseRef-GUST-Font-License-1.0", [f"{FONT_DIR}/NewComputerModern-DejaVu-NOTICE.txt"]),
    ("DejaVu Sans Mono", f"{FONT_DIR}/DejaVuSansMono.ttf", "Bitstream-Vera", [f"{FONT_DIR}/NewComputerModern-DejaVu-NOTICE.txt"]),
]
bundled = set(os.path.basename(p) for p in glob.glob(f"{FONT_DIR}/*.[ot]tf") + glob.glob("Apps/Shared/Fonts/*.[ot]tf"))
covered = set()

def font_version(path):
    b = open(path, 'rb').read()
    for i in range(struct.unpack('>H', b[4:6])[0]):
        tag, _, off, _ = struct.unpack('>4sIII', b[12 + 16 * i:28 + 16 * i])
        if tag == b'name':
            break
    _, count, strings = struct.unpack('>HHH', b[off:off + 6])
    for i in range(count):
        pid, _, lid, nid, length, o = struct.unpack('>6H', b[off + 6 + 12 * i:off + 18 + 12 * i])
        if nid == 5 and pid == 3 and lid == 0x409:
            s = b[off + strings + o:off + strings + o + length].decode('utf-16-be')
            return re.search(r'\d+(\.\d+)*', s).group(0)
    sys.exit(f"no version in {path}")

for name, vfile, spdx, files in FONTS:
    stem = re.split(r'[-.]', os.path.basename(vfile))[0].replace('Variable', '')
    if 'NewCM10' in vfile:
        covered |= {f for f in bundled if f.startswith('NewCM10-') and (('Regular' in f) == ('Regular' in vfile))}
    else:
        covered |= {f for f in bundled if f.startswith(stem)}
    components.append(dict(kind="Fonts", name=name, version=font_version(vfile), spdx=spdx,
                           texts=[(os.path.basename(f), read(f)) for f in files]))
if bundled - covered:
    sys.exit(f"tools/notices.sh: add these bundled fonts to FONTS: {sorted(bundled - covered)}")

# Swift packages the apps link: the pins of the packages in Packages/, and Sparkle (project.yml, Mac only).
SWIFT = {  # identity: (name, SPDX, GitHub repo)
    "grdb.swift": ("GRDB.swift", "MIT", "groue/GRDB.swift"),
    "sparkle": ("Sparkle", "MIT AND BSD-2-Clause AND Zlib", "sparkle-project/Sparkle"),
}
pins = {}
for resolved in sorted(glob.glob("Packages/*/Package.resolved")):
    for pin in json.load(open(resolved))["pins"]:
        pins[pin["identity"]] = (pin["state"]["version"], pin["state"]["revision"])
spec = open("project.yml").read()
sparkle = re.search(r'\n  Sparkle:\n(?:    .*\n)*?    exactVersion: ([\d.]+)', spec)
if not sparkle:
    sys.exit("tools/notices.sh: no Sparkle exactVersion in project.yml")
pins["sparkle"] = (sparkle.group(1), sparkle.group(1))

def github_license_files(repo, ref):
    cache = f"build/notices/{repo.replace('/', '_')}@{ref}"
    if not os.path.isdir(cache):
        req = urllib.request.Request(f"https://api.github.com/repos/{repo}/contents?ref={ref}",
                                     headers={"User-Agent": "bit-notices", "Accept": "application/vnd.github+json"})
        listing = json.load(urllib.request.urlopen(req, timeout=30))
        tmp = cache + ".tmp"
        os.makedirs(tmp, exist_ok=True)
        for item in listing:
            if item["type"] == "file" and LICENSE_FILE.match(item["name"]):
                data = urllib.request.urlopen(f"https://raw.githubusercontent.com/{repo}/{ref}/{item['name']}", timeout=30).read()
                open(os.path.join(tmp, item["name"]), 'wb').write(data)
        os.rename(tmp, cache)
    return [(f, read(os.path.join(cache, f))) for f in sorted(os.listdir(cache))]

for identity, (version, ref) in sorted(pins.items()):
    if identity not in SWIFT:
        sys.exit(f"tools/notices.sh: add the Swift package {identity} to SWIFT (name, SPDX, repo)")
    name, spdx, repo = SWIFT[identity]
    texts = github_license_files(repo, ref)
    if not texts:
        sys.exit(f"tools/notices.sh: no license file in {repo} at {ref}")
    components.append(dict(kind="Swift packages", name=name, version=version, spdx=spdx, texts=texts))

# Rust: the crates linked into libbit_typst.a.
m = json.load(open(meta_path))
packages = {p["id"]: p for p in m["packages"]}
nodes = {n["id"]: n for n in m["resolve"]["nodes"]}
root = m["resolve"]["root"]
linked, stack = set(), [root]
while stack:
    pid = stack.pop()
    if pid in linked:
        continue
    linked.add(pid)
    for dep in nodes[pid]["deps"]:
        if not any(k["kind"] is None for k in dep["dep_kinds"]):
            continue  # build- or dev-dependency only
        if any("proc-macro" in t["kind"] for t in packages[dep["pkg"]]["targets"]):
            continue  # runs in the compiler; not linked
        stack.append(dep["pkg"])
linked.discard(root)

for pid in sorted(linked, key=lambda i: (packages[i]["name"], packages[i]["version"])):
    p = packages[pid]
    spdx = (p["license"] or "").replace(" / ", " OR ").replace("/", " OR ")
    d = os.path.dirname(p["manifest_path"])
    files = sorted(f for f in os.listdir(d) if LICENSE_FILE.match(f) and os.path.isfile(os.path.join(d, f)))
    if p.get("license_file"):
        lf = os.path.normpath(p["license_file"])
        if lf not in files:
            files.append(lf)
    texts = [(os.path.basename(f), read(os.path.join(d, f))) for f in files]
    note = None
    if not texts:
        offered = re.findall(r'[A-Za-z0-9.\-]+', spdx)
        pick = next((s for s in STANDARD if s in offered), None)
        if not pick:
            sys.exit(f"tools/notices.sh: {p['name']} {p['version']} ships no license file and offers no license in tools/licenses/ ({spdx})")
        texts = [(f"{pick} (standard text)", read(STANDARD[pick]))]
        note = f"ships no license file; {pick} applies"
    components.append(dict(kind="Rust crates (Typst)", name=p["name"], version=p["version"], spdx=spdx,
                           texts=texts, note=note))

lic = f"{sysroot}/share/doc/rust/licenses"
components.append(dict(kind="Rust crates (Typst)", name="Rust standard library", version=rustc,
                       spdx="(Apache-2.0 OR MIT) AND Unicode-3.0",
                       texts=[("Apache-2.0 (standard text)", read(STANDARD["Apache-2.0"])),
                              ("Unicode-3.0", read(f"{lic}/Unicode-3.0.txt"))]))

# One copy of each distinct text, numbered by how many components use it.
users = {}
for c in components:
    for label, text in c["texts"]:
        users.setdefault(text, []).append((c, label))
order = sorted(users, key=lambda t: (-len(users[t]), users[t][0][0]["name"].lower(), t))
number = {t: i + 1 for i, t in enumerate(order)}

out = []
w = out.append
w("bit: third-party notices")
w("")
# One line per paragraph, so it rewraps to the window.
w("bit is free software under the GNU Affero General Public License, version 3 (LICENSE in its source). "
  "It includes the components below, each under its own license. Each component lists its license (SPDX) "
  "and the numbers of the license texts that follow; components that share a text share one copy.")
w("")
w("Generated by tools/notices.sh.")
for kind in ["Fonts", "Swift packages", "Rust crates (Typst)"]:
    group = [c for c in components if c["kind"] == kind]
    w("")
    w(f"{kind} ({len(group)})")
    w("")
    for c in group:
        refs = ", ".join(str(n) for n in sorted({number[t] for _, t in c["texts"]}))
        note = f"; {c['note']}" if c.get("note") else ""
        w(f"- {c['name']} {c['version']}: {c['spdx']}{note} [{refs}]")
w("")
w("License texts")
for t in order:
    w("")
    w("=" * 78)
    names = sorted({f"{c['name']} {c['version']}" for c, _ in users[t]}, key=str.lower)
    labels = sorted({label for _, label in users[t]})
    w(f"[{number[t]}] {', '.join(labels)}")
    line = "Used by:"
    for i, n in enumerate(names):
        piece = f" {n}{',' if i < len(names) - 1 else ''}"
        if len(line) + len(piece) > 78:
            w(line)
            line = " "
        line += piece
    w(line)
    w("=" * 78)
    w("")
    w(t)
w("")
open(out_path, "w").write("\n".join(out))

if check == "1":
    sys.exit(0)
from collections import Counter
counts = Counter(c["spdx"] for c in components)
print(f"{len(components)} components, {len(order)} distinct license texts", file=sys.stderr)
for spdx, n in sorted(counts.items(), key=lambda x: (-x[1], x[0])):
    print(f"  {n:4}  {spdx}", file=sys.stderr)
PY

if [ $CHECK = 1 ]; then
  if ! cmp -s "$META.txt" "$OUT"; then
    echo "$OUT is out of date: run tools/notices.sh and commit it."; exit 1
  fi
  echo "$OUT is up to date."
else
  cp "$META.txt" "$OUT"
  echo "wrote $OUT ($(wc -c < "$OUT" | tr -d ' ') bytes)"
fi
