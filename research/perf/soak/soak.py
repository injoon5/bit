#!/usr/bin/env python3
"""The sync soak (research/perf/results-soak.md).

Two scratch Mac instances on one `wrangler dev` vault, Nearby on, plus the remote agent API.
For DURATION minutes it drives random edits through each instance's agent socket (`soak.*`
needs `-BitSoak YES`) and the agent API, cuts and restores the server (wrangler dev stopped and
started on the same state) and the peer link, and watches both stores for text that goes back.
Then it lets everything settle and checks: every store and the server snapshot agree, the
synced revisions agree, every line written is there exactly once (or kept as a version, or
deleted for good on purpose), memory levels off, the CPU goes idle.

usage: soak.py <scratch dir> [minutes] [seed]
Never point it at your notes: it only makes its own stores under <scratch dir>.
"""
import hashlib, json, os, random, re, signal, socket, sqlite3, subprocess, sys, time, urllib.request, urllib.error
from datetime import date, timedelta

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
BIT = os.path.join(ROOT, "build/dd/Build/Products/Release/bit.app/Contents/MacOS/bit")
SERVER = "http://127.0.0.1:8787"
S = os.path.abspath(sys.argv[1])
MINUTES = float(sys.argv[2]) if len(sys.argv) > 2 else 30
SEED = int(sys.argv[3]) if len(sys.argv) > 3 else 1
rng = random.Random(SEED)
os.makedirs(S, exist_ok=True)
LOG = open(os.path.join(S, "soak.log"), "a", buffering=1)
T0 = time.time()


def log(*a):
    line = f"{time.time() - T0:8.1f} " + " ".join(str(x) for x in a)
    print(line, flush=True)
    LOG.write(line + "\n")


# ---------------------------------------------------------------- wrangler dev

class Wrangler:
    def __init__(self):
        self.p = None
        self.state = os.path.join(S, "wrangler-state")

    def start(self):
        out = open(os.path.join(S, "wrangler.log"), "a")
        self.p = subprocess.Popen(["npx", "wrangler", "dev", "--port", "8787", "--persist-to", self.state],
                                  cwd=os.path.join(ROOT, "Server"), stdout=out, stderr=subprocess.STDOUT, start_new_session=True)
        for _ in range(120):
            try:
                urllib.request.urlopen(SERVER + "/api/features", timeout=2)
                return
            except urllib.error.HTTPError:
                return
            except Exception:
                time.sleep(0.5)
        raise SystemExit("wrangler dev didn't start")

    def stop(self):
        if not self.p:
            return
        try:
            os.killpg(self.p.pid, signal.SIGINT)
            self.p.wait(timeout=20)
        except Exception:
            try:
                os.killpg(self.p.pid, signal.SIGKILL)
            except Exception:
                pass
        self.p = None

    @property
    def up(self):
        return self.p is not None


# ---------------------------------------------------------------- Mac instances

def socket_path(db):
    real = os.path.join(os.path.realpath(os.path.dirname(db)), os.path.basename(db))
    nxt = real + ".sock"
    if len(nxt.encode()) < 104:
        return nxt
    h = hashlib.sha256(real.encode()).digest()[:8].hex()
    for tmp in [os.environ.get("TMPDIR", ""), subprocess.run(["getconf", "DARWIN_USER_TEMP_DIR"], capture_output=True, text=True).stdout.strip()]:
        p = os.path.join(tmp, f"bit-agent-{h}.sock")
        if os.path.exists(p):
            return p
    return os.path.join(os.environ.get("TMPDIR", "/tmp"), f"bit-agent-{h}.sock")


class Instance:
    def __init__(self, name, seed):
        self.name = name
        self.dir = os.path.join(S, name)
        os.makedirs(self.dir, exist_ok=True)
        self.db = os.path.join(self.dir, "bit.sqlite")
        self.seed = seed
        self.p = None
        self.rpc_id = 0
        self.peers_on = True

    def launch(self):
        args = [BIT, "-BitDatabase", self.db, "-BitServer", SERVER, "-BitDevSignIn", "YES", "-BitBackground", "YES",
                "-BitSyncLog", "YES", "-BitSoak", "YES"]
        if self.seed:
            args += ["-BitSeed", "YES"]
        out = open(os.path.join(self.dir, "app.log"), "a")
        self.p = subprocess.Popen(args, stdout=out, stderr=subprocess.STDOUT)
        for _ in range(120):
            if os.path.exists(socket_path(self.db)):
                break
            time.sleep(0.5)
        time.sleep(1)
        log(self.name, "launched pid", self.p.pid)

    def quit(self):
        if self.p:
            self.p.terminate()
            try:
                self.p.wait(timeout=20)
            except Exception:
                self.p.kill()
            self.p = None

    def call(self, method, params=None, timeout=15):
        self.rpc_id += 1
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(timeout)
        try:
            s.connect(socket_path(self.db))
            req = [{"jsonrpc": "2.0", "id": 0, "method": "hello", "params": {"agent": "soak"}},
                   {"jsonrpc": "2.0", "id": self.rpc_id, "method": method, "params": params or {}}]
            s.sendall(("\n".join(json.dumps(r, ensure_ascii=False) for r in req) + "\n").encode())
            buf = b""
            while buf.count(b"\n") < 2:
                chunk = s.recv(1 << 20)
                if not chunk:
                    break
                buf += chunk
        finally:
            s.close()
        lines = [json.loads(l) for l in buf.decode().split("\n") if l.strip()]
        r = lines[-1] if lines else {}
        if "error" in r:
            raise RuntimeError(r["error"].get("message"))
        res = r.get("result")
        if isinstance(res, dict) and "error" in res and method.startswith("soak."):
            raise RuntimeError(res["error"])
        return res

    def ro(self):
        db = sqlite3.connect(f"file:{self.db}?mode=ro", uri=True, timeout=10)
        db.row_factory = sqlite3.Row
        return db

    def credentials(self):
        with self.ro() as db:
            r = db.execute("select value from meta where key like 'syncCredentials:%'").fetchone()
        return json.loads(r[0]) if r else None

    def footprint(self):
        out = subprocess.run(["vmmap", "--summary", str(self.p.pid)], capture_output=True, text=True).stdout
        m = re.search(r"Physical footprint:\s+([\d.]+)([KMG])", out)
        if not m:
            return None
        v = float(m.group(1))
        return v / 1024 if m.group(2) == "K" else v * 1024 if m.group(2) == "G" else v

    def cputime(self):
        out = subprocess.run(["ps", "-o", "cputime=", "-p", str(self.p.pid)], capture_output=True, text=True).stdout.strip()
        parts = [float(x) for x in re.split(r"[:]", out)] if out else [0]
        sec = 0.0
        for x in parts:
            sec = sec * 60 + x
        return sec


# ---------------------------------------------------------------- the world

class Tokens:
    """Every line written: token → where, and which ones were replaced on purpose."""
    def __init__(self):
        self.n = 0
        self.written = {}       # token → (page id, writer)
        self.replaced = set()   # tokens a replace took out on purpose
        self.kind = {}          # token → the action that wrote it
        self.action = ""

    def new(self, page, writer, korean=None):
        self.n += 1
        t = f"tk{self.n:05d}"
        self.written[t] = (page, writer)
        self.kind[t] = self.action
        if korean is None:
            korean = rng.random() < 0.4
        text = rng.choice(["한글 문장", "오늘의 메모", "가나다라 마바사", "동기화 시험"]) if korean else rng.choice(["a line", "sync soak", "plain text", "notes"])
        return t, f"{text} {t}"

    def forget(self, t):
        self.written.pop(t, None)


TOK = re.compile(r"tk\d{5}")


def pages(inst, live=True):
    with inst.ro() as db:
        rows = db.execute("select id, parentId, kind, trashedAt, title, body, dailyDate from page").fetchall()
    return [dict(r) for r in rows if (not live or r["trashedAt"] is None)]


class Soak:
    def __init__(self):
        self.w = Wrangler()
        self.a = Instance("a", seed=True)
        self.b = Instance("b", seed=False)
        self.inst = [self.a, self.b]
        self.tok = Tokens()
        self.agent_token = None
        self.collection = None
        self.counts = {}
        self.events = []
        self.seen = {}           # (instance, token) → present now
        self.flicker = []
        self.mem = {"a": [], "b": []}
        self.server_down_until = 0
        self.peer_off = {}       # instance name → time to turn back on

    def count(self, what, ok=True):
        k = what if ok else what + " (failed)"
        self.counts[k] = self.counts.get(k, 0) + 1

    # -------------------------------------------------------- setup

    def setup(self):
        self.w.start()
        log("wrangler up")
        self.a.launch()
        time.sleep(8)
        self.b.launch()
        for _ in range(120):
            if self.a.credentials() and self.b.credentials():
                break
            time.sleep(1)
        log("signed in", self.a.credentials()["device"], self.b.credentials()["device"])
        # The first to sign in looks for devices again (peers start once the vault has two).
        for i in self.inst:
            i.call("soak.peers", {"on": False})
            time.sleep(1)
            i.call("soak.peers", {"on": True})
        req = urllib.request.Request(SERVER + "/api/agents", data=json.dumps({"name": "soak", "scope": "write"}).encode(),
                                     headers={"Authorization": "Bearer " + self.a.credentials()["token"], "Content-Type": "application/json"})
        self.agent_token = json.load(urllib.request.urlopen(req))["token"]
        r = self.a.call("create_page", {"title": "Soak shelf", "kind": "collection"})
        self.collection = r["id"]
        time.sleep(20)
        self.sample_memory("start")

    def sample_memory(self, label):
        for i in self.inst:
            mb = i.footprint()
            self.mem[i.name].append((round(time.time() - T0), label, mb))
            log("memory", i.name, label, f"{mb:.1f} MB" if mb else "?")

    # -------------------------------------------------------- actions

    def pick(self, inst, kinds=("note",), live=True, with_tokens=False):
        ps = [p for p in pages(inst, live) if p["kind"] in kinds and (not with_tokens or TOK.search(p["body"]))]
        return rng.choice(ps) if ps else None

    def remote(self, tool, args):
        req = urllib.request.Request(SERVER + "/api/agent/" + tool, data=json.dumps(args, ensure_ascii=False).encode(),
                                     headers={"Authorization": "Bearer " + self.agent_token, "Content-Type": "application/json"})
        return json.load(urllib.request.urlopen(req, timeout=15))

    def act(self):
        i = rng.choice(self.inst)
        r = rng.random()
        self.tok.action = next(name for bound, name in [(0.08, "create"), (0.30, "append"), (0.45, "replace"), (0.53, "body"),
                                                        (0.60, "property"), (0.66, "row"), (0.74, "append_daily"), (0.82, "agent"),
                                                        (2, "tree")] if r < bound)
        try:
            if r < 0.08:
                parent = self.pick(i) if rng.random() < 0.3 else None
                t1, l1 = self.tok.new("?", i.name)
                t2, l2 = self.tok.new("?", i.name)
                res = i.call("create_page", {"markdown": f"# Soak {self.tok.n} 페이지\n\n{l1}\n\n{l2}\n",
                                             **({"parentId": parent["id"]} if parent else {})})
                for t in (t1, t2):
                    self.tok.written[t] = (res["id"], i.name)
                self.count("create")
            elif r < 0.30:
                p = self.pick(i, ("note", "daily"))
                if not p:
                    return
                t, line = self.tok.new(p["id"], i.name)
                try:
                    i.call("update_page", {"id": p["id"], "append": line})
                except Exception:
                    self.tok.forget(t)
                    raise
                self.count("append")
            elif r < 0.45:
                # The same paragraph on both devices at nearly the same time.
                p = self.pick(i, ("note", "daily"), with_tokens=True)
                if not p:
                    return
                lines = [l for l in p["body"].split("\n") if TOK.search(l)]
                old = rng.choice(lines)
                for j in ([i, self.other(i)] if rng.random() < 0.6 else [i]):
                    t, line = self.tok.new(p["id"], j.name)
                    try:
                        j.call("update_page", {"id": p["id"], "replace": {"find": old, "with": line}})
                        self.tok.replaced.update(TOK.findall(old))
                        self.count("replace")
                    except Exception:
                        self.tok.forget(t)
                        self.count("replace", False)
            elif r < 0.53:
                p = self.pick(i, ("note",))
                if not p:
                    return
                rd = i.call("read_page", {"id": p["id"]})
                body = rd.get("body") or rd.get("markdown") or ""
                lines = body.split("\n")
                t, line = self.tok.new(p["id"], i.name)
                at = rng.randrange(1, max(2, len(lines)))
                lines.insert(at, line)
                try:
                    i.call("update_page", {"id": p["id"], "body": "\n".join(lines), "baseUpdated": rd["updated"]})
                except Exception:
                    self.tok.forget(t)
                    raise
                self.count("body with baseUpdated")
            elif r < 0.60:
                kinds = {p["id"]: p["kind"] for p in pages(i, live=False)}
                rows = [p for p in pages(i) if p["kind"] == "note" and p["parentId"] == self.collection]
                plain = [p for p in pages(i) if p["kind"] == "note" and kinds.get(p["parentId"]) != "collection"]
                if rows and rng.random() < 0.5:
                    i.call("set_property", {"id": rng.choice(rows)["id"], "name": "Status", "value": rng.choice(["Todo", "Doing", "Done", None])})
                    self.count("row property")
                elif plain:
                    i.call("set_property", {"id": rng.choice(plain)["id"], "name": rng.choice(["Mood", "점수"]),
                                            "value": rng.choice(["좋음", "fine", None, 3, 7])})
                    self.count("property")
            elif r < 0.66:
                t, line = self.tok.new("?", i.name)
                res = i.call("create_page", {"title": f"Row {self.tok.n} 행", "parentId": self.collection})
                i.call("update_page", {"id": res["id"], "append": line})
                self.tok.written[t] = (res["id"], i.name)
                self.count("collection row")
            elif r < 0.74:
                day = (date.today() - timedelta(days=rng.randrange(0, 3))).isoformat()
                t, line = self.tok.new("daily:" + day, i.name)
                try:
                    res = i.call("append_daily", {"text": line, "date": day})
                    self.tok.written[t] = (res["id"], i.name)
                except Exception:
                    self.tok.forget(t)
                    raise
                self.count("append_daily")
            elif r < 0.82:
                if not self.w.up:
                    return
                kind = rng.random()
                if kind < 0.4:
                    day = (date.today() - timedelta(days=rng.randrange(0, 3))).isoformat()
                    t, line = self.tok.new("daily:" + day, "agent")
                    try:
                        res = self.remote("append_daily", {"text": line, "date": day})
                        self.tok.written[t] = (res["id"], "agent")
                    except Exception:
                        self.tok.forget(t)
                        raise
                    self.count("agent append_daily")
                else:
                    p = self.pick(i, ("note",))
                    if not p:
                        return
                    t, line = self.tok.new(p["id"], "agent")
                    try:
                        self.remote("update_page", {"id": p["id"], "append": line})
                    except Exception:
                        self.tok.forget(t)
                        raise
                    self.count("agent append")
            elif r < 0.88:
                p = self.pick(i, ("note",))
                if not p:
                    return
                target = self.pick(i, ("note",)) if rng.random() < 0.6 else None
                if target and target["id"] == p["id"]:
                    target = None
                i.call("soak.move", {"id": p["id"], "parent": target["id"] if target else None, "index": rng.randrange(0, 5)})
                self.count("move")
            elif r < 0.93:
                p = self.pick(i, ("note",))
                if p:
                    i.call("soak.trash", {"id": p["id"]})
                    self.count("trash")
            elif r < 0.975:
                ps = [p for p in pages(i, live=False) if p["trashedAt"] is not None and p["kind"] == "note"]
                if ps:
                    i.call("soak.restore", {"id": rng.choice(ps)["id"]})
                    self.count("restore")
            else:
                ps = [p for p in pages(i, live=False) if p["trashedAt"] is not None and p["kind"] == "note"]
                if ps:
                    p = rng.choice(ps)
                    i.call("soak.deleteForever", {"id": p["id"]})
                    self.events.append((time.time() - T0, "deleteForever", i.name, p["id"]))
                    self.count("delete for good")
        except Exception as e:
            self.count("error: " + str(e)[:60])

    def other(self, i):
        return self.b if i is self.a else self.a

    # -------------------------------------------------------- cuts

    def cuts(self, now):
        if self.w.up and now > self.server_down_until and rng.random() < 1 / 150:
            down = rng.uniform(10, 60)
            log("server down for", round(down), "s")
            self.w.stop()
            self.server_down_until = now + down
            self.count("server cut")
        elif not self.w.up and now > self.server_down_until:
            self.w.start()
            self.server_down_until = now + rng.uniform(60, 180)
            log("server up")
        for i in self.inst:
            if i.name in self.peer_off:
                if now > self.peer_off[i.name]:
                    i.call("soak.peers", {"on": True})
                    del self.peer_off[i.name]
                    log("peers on", i.name)
            elif not self.peer_off and rng.random() < 1 / 120:
                i.call("soak.peers", {"on": False})
                self.peer_off[i.name] = now + rng.uniform(15, 60)
                self.count("peer cut")
                log("peers off", i.name)

    # -------------------------------------------------------- watching

    def watch(self):
        """Text that goes back: a token that was in a page leaves it without a replace, then returns."""
        for i in self.inst:
            try:
                ps = pages(i, live=False)
            except Exception:
                continue
            present = {}
            for p in ps:
                for t in TOK.findall(p["body"]):
                    present[t] = p["id"]
            for t, page in present.items():
                k = (i.name, t)
                prev = self.seen.get(k)
                if prev == "gone":
                    self.flicker.append((round(time.time() - T0), i.name, t, page))
                    log("flicker: back", i.name, t, page)
                self.seen[k] = "here"
            for (name, t), state in list(self.seen.items()):
                if name == i.name and state == "here" and t not in present and t not in self.tok.replaced:
                    self.seen[(name, t)] = "gone"

    # -------------------------------------------------------- run

    def run(self):
        self.setup()
        end = T0 + MINUTES * 60
        next_mem = time.time() + 300
        next_watch = time.time() + 3
        while time.time() < end:
            now = time.time()
            self.cuts(now)
            self.act()
            if now > next_watch:
                self.watch()
                next_watch = now + 3
            if now > next_mem:
                self.sample_memory("t+%dm" % round((now - T0) / 60))
                next_mem = now + 300
            time.sleep(rng.uniform(0.3, 1.5))
        log("driving done", json.dumps(self.counts, ensure_ascii=False))
        self.settle()

    def settle(self):
        if not self.w.up:
            self.w.start()
        for i in self.inst:
            i.call("soak.peers", {"on": True})
        self.peer_off = {}
        t = time.time()
        while time.time() - t < 600:
            if self.converged():
                break
            time.sleep(5)
        log("settled after", round(time.time() - t), "s")
        time.sleep(30)
        self.watch()
        self.sample_memory("settled")
        # Idle CPU: a minute with nothing to do.
        c0 = {i.name: i.cputime() for i in self.inst}
        time.sleep(60)
        for i in self.inst:
            log("idle cpu", i.name, f"{i.cputime() - c0[i.name]:.2f} s in 60 s")
        self.report()

    def server_snapshot(self):
        req = urllib.request.Request(SERVER + "/api/snapshot", headers={"Authorization": "Bearer " + self.a.credentials()["token"]})
        return json.load(urllib.request.urlopen(req, timeout=30))

    def store_state(self, i):
        with i.ro() as db:
            ps = {r["id"]: dict(r) for r in db.execute("select * from page")}
            revs = sorted((r["uid"], r["pageId"], r["body"]) for r in db.execute("select uid, pageId, body from revision where uid is not null"))
            outbox = db.execute("select count(*) from outbox").fetchone()[0]
            parked = db.execute("select count(*) from parked_op").fetchone()[0]
            tombs = {r[0] for r in db.execute("select id from tombstone")}
        return ps, revs, outbox, parked, tombs

    FIELDS = ["parentId", "sortKey", "kind", "body", "icon", "iconColor", "pinned", "trashedAt", "dailyDate", "props"]

    def norm(self, p):
        d = {k: p.get(k) for k in self.FIELDS}
        d["pinned"] = bool(d["pinned"])
        d["trashedAt"] = d["trashedAt"] is not None
        d["props"] = json.loads(d["props"] or "{}")
        return d

    def server_pages(self, snap):
        out = {}
        for e in snap["entities"]:
            if e["entity"] != "page" or e.get("deleted"):
                continue
            f = e["fields"]
            out[e["id"]] = {"parentId": f.get("parentId"), "sortKey": f.get("sortKey"), "kind": f.get("kind"), "body": f.get("body"),
                            "icon": f.get("icon"), "iconColor": f.get("iconColor"), "pinned": bool(f.get("pinned")),
                            "trashedAt": f.get("trashedAt") is not None, "dailyDate": f.get("dailyDate"),
                            "props": {k[6:]: v for k, v in f.items() if k.startswith("props.") and v is not None}}
        return out

    def differences(self):
        sa, sb = self.store_state(self.a), self.store_state(self.b)
        diffs = []
        if sa[2] or sb[2]:
            diffs.append(f"outbox a={sa[2]} b={sb[2]}")
        if sa[3] or sb[3]:
            diffs.append(f"parked a={sa[3]} b={sb[3]}")
        pa = {k: self.norm(v) for k, v in sa[0].items()}
        pb = {k: self.norm(v) for k, v in sb[0].items()}
        for pid in sorted(set(pa) | set(pb)):
            if pa.get(pid) != pb.get(pid):
                d = [k for k in self.FIELDS if (pa.get(pid) or {}).get(k) != (pb.get(pid) or {}).get(k)] if pid in pa and pid in pb else ["only on " + ("a" if pid in pa else "b")]
                diffs.append(f"a/b {pid} {d}")
        try:
            sp = self.server_pages(self.server_snapshot())
        except Exception as e:
            return diffs + [f"server: {e}"]
        for pid in sorted(set(pa) | set(sp)):
            x, y = pa.get(pid), sp.get(pid)
            if x is None or y is None:
                diffs.append(f"a/server {pid} only on {'a' if y is None else 'server'}")
                continue
            d = [k for k in self.FIELDS if x[k] != y[k]]
            if d:
                diffs.append(f"a/server {pid} {d}")
        if sa[1] != sb[1]:
            diffs.append(f"revisions a={len(sa[1])} b={len(sb[1])}")
        return diffs

    def converged(self):
        try:
            return not self.differences()
        except Exception as e:
            log("compare failed", e)
            return False

    def report(self):
        diffs = self.differences()
        log("differences", len(diffs))
        for d in diffs[:40]:
            log("  ", d)
        snap = self.server_snapshot()
        server_revs = sorted((e["id"], e["fields"].get("pageId"), e["fields"].get("body")) for e in snap["entities"] if e["entity"] == "revision")
        sa = self.store_state(self.a)
        log("synced revisions a", len(sa[1]), "server", len(server_revs), "equal", [r[0] for r in sa[1]] == [r[0] for r in server_revs])
        dup = {}
        for uid, page, body in sa[1]:
            dup[(page, body)] = dup.get((page, body), 0) + 1
        log("duplicate revisions (same page and body)", sum(1 for v in dup.values() if v > 1))
        # Every line written.
        bodies = [p["body"] for p in sa[0].values() if True]
        live_count = {}
        for b in bodies:
            for t in TOK.findall(b):
                live_count[t] = live_count.get(t, 0) + 1
        # Versions a merge kept (the losing side of a conflict), not the body before an edit.
        with self.a.ro() as db:
            in_revs = set(t for (b,) in db.execute("select body from revision where reason in ('sync', 'conflict')") for t in TOK.findall(b))
        tombs = sa[4]
        lost, dups, kept_as_version, deleted = [], [], 0, 0
        for t, (page, who) in self.tok.written.items():
            n = live_count.get(t, 0)
            if n > 1:
                dups.append((t, n))
            if n == 0:
                if page in tombs or t in self.tok.replaced:
                    deleted += 1
                elif t in in_revs:
                    kept_as_version += 1
                else:
                    lost.append((t, page, who))
        log(f"lines written {len(self.tok.written)}; in a page {sum(1 for t in self.tok.written if live_count.get(t))}; "
            f"only in a merge's losing version {kept_as_version}; replaced or deleted for good on purpose {deleted}; lost {len(lost)}; more than once {len(dups)}")
        by_kind = {}
        for t, (page, who) in self.tok.written.items():
            if live_count.get(t, 0) == 0 and t in in_revs and not (page in tombs or t in self.tok.replaced):
                k = self.tok.kind.get(t, "?")
                by_kind[k] = by_kind.get(k, 0) + 1
        log("only in a losing version, by what wrote them", json.dumps(by_kind))
        json.dump({"written": self.tok.written, "replaced": sorted(self.tok.replaced), "kind": self.tok.kind},
                  open(os.path.join(S, "tokens.json"), "w"), ensure_ascii=False)
        for x in lost[:20]:
            log("  lost", x)
        for x in dups[:20]:
            log("  twice", x)
        log("flicker events", len(self.flicker))
        for f in self.flicker[:20]:
            log("  ", f)
        for i in self.inst:
            logf = i.db + ".synclog"
            text = open(logf, errors="replace").read() if os.path.exists(logf) else ""
            stats = {k: sum(int(x) for x in re.findall(k + r"=(\d+)", text)) for k in ["merged", "conflicts", "recovered", "parked"]}
            log("synclog", i.name, stats, "reconnects", text.count("disconnected;"))
        log("memory", json.dumps(self.mem))
        log("counts", json.dumps(self.counts, ensure_ascii=False))

    def cleanup(self):
        for i in self.inst:
            i.quit()
        self.w.stop()


if __name__ == "__main__":
    s = Soak()
    try:
        s.run()
    finally:
        s.cleanup()
