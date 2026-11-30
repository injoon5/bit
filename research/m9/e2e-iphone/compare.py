import sqlite3, json, sys, hashlib, urllib.request
# usage: compare.py <iphone.sqlite> <mac.sqlite> [server]
F = ["parentId","kind","body","title_","icon","iconColor","pinned","trashedAt","dailyDate","props","views","schema","propOrder","query","sortKey"]
def h(s): return hashlib.md5((s or "").encode()).hexdigest()[:8]
def store(path):
    db = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    db.row_factory = sqlite3.Row
    pages = {}
    for r in db.execute("select * from page"):
        pages[r["id"]] = dict(parent=r["parentId"], kind=r["kind"], body=h(r["body"]), trashed=r["trashedAt"] is not None,
            pinned=bool(r["pinned"]), daily=r["dailyDate"], props=json.loads(r["props"] or "{}"), views=h(r["views"]),
            icon=r["icon"], sortKey=r["sortKey"], _body=r["body"])
    revs = {}
    for r in db.execute("select pageId, reason, count(*) n from revision where uid is not null group by pageId, reason"):
        revs.setdefault(r["pageId"], {})[r["reason"]] = r["n"]
    out = db.execute("select count(*) from outbox").fetchone()[0]
    tomb = {r[0] for r in db.execute("select id from tombstone")}
    return pages, revs, out, tomb
def server(token):
    req = urllib.request.Request("http://127.0.0.1:8787/api/snapshot", headers={"Authorization": "Bearer " + token})
    snap = json.load(urllib.request.urlopen(req))
    pages = {}
    for e in snap["entities"]:
        if e["entity"] != "page": continue
        f = e["fields"]
        if f.get("deleted") or e.get("deleted"): continue
        pages[e["id"]] = dict(parent=f.get("parentId"), kind=f.get("kind"), body=h(f.get("body")), trashed=f.get("trashedAt") is not None,
            pinned=bool(f.get("pinned")), daily=f.get("dailyDate"), props={k[6:]: v for k, v in f.items() if k.startswith("props.") and v is not None}, views=h(json.dumps(f.get("views")) if f.get("views") is not None and not isinstance(f.get("views"), str) else f.get("views")),
            icon=f.get("icon"), sortKey=f.get("sortKey"))
    return pages, snap
ip, irev, iout, itomb = store(sys.argv[1]); mp, mrev, mout, mtomb = store(sys.argv[2])
keys = ["parent","kind","body","trashed","pinned","daily","props","icon","sortKey","views"]
diff = 0
for pid in sorted(set(ip) | set(mp)):
    a, b = ip.get(pid), mp.get(pid)
    if a is None or b is None:
        print("only on", "mac" if a is None else "iphone", pid, (a or b).get("_body","")[:40].replace("\n"," | ")); diff += 1; continue
    d = [k for k in keys if a[k] != b[k]]
    if d: diff += 1; print("differs", pid, d, a["_body"][:40].replace("\n"," | "), "||", b["_body"][:40].replace("\n"," | "))
print(f"pages iphone {len(ip)} mac {len(mp)}; differing {diff}; outbox iphone {iout} mac {mout}; tombstones {len(itomb)}/{len(mtomb)}")
print("synced revisions iphone", sum(sum(v.values()) for v in irev.values()), "mac", sum(sum(v.values()) for v in mrev.values()))
if irev != mrev:
    for pid in sorted(set(irev)|set(mrev)):
        if irev.get(pid) != mrev.get(pid): print("  revs differ", pid, irev.get(pid), mrev.get(pid))
if len(sys.argv) > 3:
    sp, snap = server(sys.argv[3])
    sd = 0
    for pid in sorted(set(sp) | set(mp)):
        a, b = sp.get(pid), mp.get(pid)
        if a is None or b is None: sd += 1; print("server: only on", "mac" if a is None else "server", pid); continue
        d = [k for k in keys if k != "views" and a[k] != b[k]]
        if d: sd += 1; print("server differs", pid, d)
    print(f"server pages {len(sp)}; differing from mac {sd}; seq {snap.get('seq')}")
