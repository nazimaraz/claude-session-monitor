#!/usr/bin/env python3
"""Tests how the app reads Remote Control sessions from the Claude app's saved page data
(macos/Sources/ClaudeAppCache.swift, RemoteSessions.swift). Unofficial. Not affiliated with
Anthropic.

    remote-sessions.py test <ClaudeSessionMonitor binary>
    remote-sessions.py write <dir> [title=status[,unread][,blocked][,offline] ...]

`write` makes a fake database to try the menu with: run the app with CSM_CLAUDE_CACHE_DIR=<dir>.
Status is running, idle or requires_action. Run it again to change the sessions.

The database is built from scratch here (LevelDB, IndexedDB keys, Snappy, V8), with made-up
sessions only.
"""
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import time

KEY = "react-query-cache"


def varint(n):
    out = bytearray()
    while n >= 0x80:
        out.append(n & 0x7F | 0x80)
        n >>= 7
    return bytes(out + bytes([n]))


# --- V8's structured-clone format

def v8(value, at=0):
    """`at` is where the bytes will be, to align two-byte strings as V8 does."""
    if value is None:
        return b"0"
    if value is True or value is False:
        return b"T" if value else b"F"
    if isinstance(value, int):
        return b"I" + varint(value << 1 if value >= 0 else (-value << 1) - 1)
    if isinstance(value, float):
        return b"N" + struct.pack("<d", value)
    if isinstance(value, str):
        try:
            data = value.encode("latin-1")
            return b'"' + varint(len(data)) + data
        except UnicodeEncodeError:
            data = value.encode("utf-16-le")
            head = b"c" + varint(len(data))
            return (b"\0" if (at + len(head)) % 2 else b"") + head + data
    if isinstance(value, bytes):   # already encoded
        return value
    out = b"o" if isinstance(value, dict) else b"A" + varint(len(value))
    for item in value.items() if isinstance(value, dict) else ((None, v) for v in value):
        for part in item if isinstance(value, dict) else item[1:]:
            out += v8(part, at + len(out))
    return out + (b"{" + varint(len(value)) if isinstance(value, dict) else b"$\0" + varint(len(value)))


def page_data(sessions, fetched_at):
    """The page data around the session list, with the value kinds the parser has to get past."""
    others = {"queryKey": ["other"], "state": {"data": {
        "map": b';"\x01kI\x02:\x02', "set": b"'I\x02I\x04,\x02", "date": b"D" + struct.pack("<d", 1e12),
        "big": b"Z\x10" + bytes(8), "sparse": b"a\x03I\x02T@\x01\x03", "undefined": b"_",
        "back": b"^\x00", "negative": -5,
    }}}
    listing = {"queryKey": ["sessions_api_list_sessions", {"statuses": ["active"]}],
               "state": {"dataUpdatedAt": float(int(fetched_at * 1000)), "status": "success",
                         "data": {"pages": [{"data": sessions, "has_more": False}], "pageParams": [None]}}}
    head = b"\xff\x15\xfe" + bytes(12) + b"\xff\x10"
    return head + v8({"timestamp": fetched_at * 1000, "clientState": {"mutations": [], "queries": [others, listing]}},
                     len(head))


# --- Snappy, with real back-references

def snappy(data):
    out, i, start, seen = bytearray(varint(len(data))), 0, 0, {}

    def literal(end):
        for at in range(start, end, 60):
            part = data[at:min(at + 60, end)]
            out.append((len(part) - 1) << 2)
            out.extend(part)
    while i + 4 <= len(data):
        word = data[i:i + 4]
        j = seen.get(word, -1)
        seen[word] = i
        if 0 <= j and i - j < 65536:
            n = 4
            while n < 64 and i + n < len(data) and data[j + n] == data[i + n]:
                n += 1
            literal(i)
            if n < 12 and i - j < 2048:
                out += bytes([(i - j) >> 8 << 5 | (n - 4) << 2 | 1, (i - j) & 0xFF])
            else:
                out += bytes([(n - 1) << 2 | 2]) + struct.pack("<H", i - j)
            i += n
            start = i
        else:
            i += 1
    literal(len(data))
    return bytes(out)


# --- IndexedDB and LevelDB

def idb_key(index, name=KEY):
    return bytes([0, 1, 1, index, 1, len(name)]) + name.encode("utf-16-be")


def stored(data, compress=True):
    return varint(38000) + (b"\xff\x11\x02" + snappy(data) if compress else data)


def block(entries, compress):
    out, last = bytearray(), b""
    for key, value in entries:
        shared = next((i for i, (a, b) in enumerate(zip(last, key)) if a != b), min(len(last), len(key)))
        out += varint(shared) + varint(len(key) - shared) + varint(len(value)) + key[shared:] + value
        last = key
    out += struct.pack("<II", 0, 1)
    return (snappy(bytes(out)) if compress else bytes(out)), compress


def table(writes):
    """[(key, value or None)] with sequence numbers from 1, one block each."""
    out, index = bytearray(), []

    def put(entries, compress):
        data, packed = block(entries, compress)
        handle = varint(len(out)) + varint(len(data))
        out.extend(data + bytes([1 if packed else 0]) + bytes(4))
        return handle
    for n, (key, value) in enumerate(writes, 1):
        internal = key + struct.pack("<Q", n << 8 | (value is not None))
        index.append((internal, put([(internal, value or b"")], n % 2 == 1)))
    meta = put([], False)
    footer = meta + put(index, False)
    return bytes(out) + footer.ljust(40, b"\0") + bytes(8)


def log(writes, first):
    out = bytearray()
    for n, (key, value) in enumerate(writes, first):
        batch = struct.pack("<QI", n, 1) + bytes([value is not None]) + varint(len(key)) + key
        batch += varint(len(value)) + value if value is not None else b""
        kind = 1
        while True:
            room = 32768 - len(out) % 32768
            if room < 7:
                out += bytes(room)
                continue
            part, batch = batch[:room - 7], batch[room - 7:]
            this = (1 if kind == 1 else 4) if not batch else (2 if kind == 1 else 3)
            out += bytes(4) + struct.pack("<HB", len(part), this) + part
            kind = 0
            if not batch:
                break
    return bytes(out)


class Database:
    def __init__(self, root):
        self.root = root
        self.files = os.path.join(root, "https_claude.ai_0.indexeddb.leveldb")
        os.makedirs(self.files, exist_ok=True)

    def write(self, name, data):
        with open(os.path.join(self.files, name), "wb") as f:
            f.write(data)

    def blob(self, number, data):
        folder = os.path.join(self.root, "https_claude.ai_0.indexeddb.blob", "1", "%02x" % (number >> 8 & 0xFF))
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, "%x" % number), "wb") as f:
            f.write(data)


def session(n, title, worker="idle", bucket="review_ready", unread=False, connection="connected", kind="bridge",
            updated="2026-12-27T12:00:00.123456Z", **more):
    return {"type": "session", "id": "session_01Test%018d" % n, "title": title, "session_status": worker,
            "worker_status": worker, "status_bucket": bucket, "unread": unread, "connection_status": connection,
            "environment_kind": kind, "updated_at": updated, "session_context": {"model": "claude-opus-5-6"}, **more}


# --- Tests

def read(binary, root):
    env = {**os.environ, "CSM_CLAUDE_CACHE_DIR": root}
    run = subprocess.run([binary, "--remote-sessions"], env=env, capture_output=True, timeout=30)
    assert run.returncode in (0, 1), "crashed: %d %s" % (run.returncode, run.stderr.decode())
    return json.loads(run.stdout) if run.returncode == 0 else None


def test(binary):
    root = tempfile.mkdtemp(prefix="csm-remote-")
    now = 1798372800.0
    old = page_data([session(1, "Old title", "running", "working")], now - 60)
    noise = [(idb_key(2), b"x"), (idb_key(1, "react-query-cache:apart:1"), b"junk"), (b"\0", b"y")]
    checks = 0

    def check(name, got, want):
        nonlocal checks
        assert got == want, "%s:\n got  %r\n want %r" % (name, got, want)
        checks += 1

    def titles(result):
        return result and [s["title"] for s in result["sessions"]]

    def fresh():
        shutil.rmtree(root)
        return Database(root)
    try:
        check("no database", read(binary, root), None)

        db = fresh()
        db.write("000005.ldb", table(noise + [(idb_key(1), stored(old))]))
        check("a table", titles(read(binary, root)), ["Old title"])

        new = page_data([
            session(1, "Çalışan — oturum", "running", "working"),
            session(2, "Asks, not opened yet", bucket="blocked", unread=True),
            session(3, "Asks, already read", bucket="blocked"),
            session(4, "Permission prompt", "requires_action", "blocked"),
            session(5, "Finished", unread=True),
            session(6, "Offline", connection="disconnected"),
            session(7, "Cloud session", kind="anthropic_cloud"),
            {"id": "session_01NoOtherFields"},
            session(8, "Bad id", id="../../etc"),
        ] + [session(n, "Filler %d" % n) for n in range(100, 400)], now)
        db.write("000006.log", log(noise + [(idb_key(1), stored(new))], 50))
        got = read(binary, root)
        check("the log is newer than the table", got["fetched_at"], "2026-12-27T12:00:00Z")
        check("states", [(s["title"], s["state"], s["needs_input"], s["unread"]) for s in got["sessions"][:5]], [
            ("Çalışan — oturum", "working", False, False),
            ("Asks, not opened yet", "waiting", True, True),
            ("Asks, already read", "idle", True, False),
            ("Permission prompt", "waiting", True, False),
            ("Finished", "idle", False, True)])
        check("offline, cloud and odd ones left out", len(got["sessions"]), 305)
        check("model and time", (got["sessions"][0]["model"], got["sessions"][0]["updated_at"]),
              ("claude-opus-5-6", "2026-12-27T12:00:00Z"))

        db.write("000006.log", log([(idb_key(1), stored(new, compress=False))], 50))
        check("uncompressed, over several log blocks", len(read(binary, root)["sessions"]), 305)

        # a value over 64 KB is in a file; the entry with index 3 has its number
        db = fresh()
        entry = b"\0" + varint(0x8179) + varint(0) + varint(9)
        db.write("000007.log", log([(idb_key(1), varint(9) + b"\xff\x11\x01\x09\x00"), (idb_key(3), entry)], 60))
        check("the blob file is missing", read(binary, root), None)
        db.blob(0x8179, b"\xff\x11\x02" + snappy(new))
        check("a blob file", len(read(binary, root)["sessions"]), 305)

        db = fresh()
        db.write("000005.ldb", table([(idb_key(1), stored(old))]))
        db.write("000006.log", log([(idb_key(1), None)], 50))
        check("deleted, as when signing out", read(binary, root), None)

        # damaged or half-written files: older data or nothing, never a crash
        whole = log([(idb_key(1), stored(old)), (idb_key(1), stored(new))], 50)
        db = fresh()
        for size in list(range(0, len(whole), 997)) + [len(whole) - 1]:
            db.write("000006.log", whole[:size])
            assert titles(read(binary, root)) in (None, ["Old title"]), "cut at %d" % size
        whole = table([(idb_key(1), stored(old))])
        db = fresh()
        for i in range(0, len(whole), 7):
            db.write("000005.ldb", whole[:i] + bytes([whole[i] ^ 0xFF]) + whole[i + 1:])
            read(binary, root)
        checks += 2
        print("remote-sessions: %d checks passed" % checks)
    finally:
        shutil.rmtree(root, ignore_errors=True)


def write(root, specs):
    os.makedirs(root, exist_ok=True)
    state = os.path.join(root, "simulated.json")
    before = {}
    if os.path.exists(state):
        with open(state) as f:
            before = json.load(f)
    now, after = time.time(), {}
    stamp = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now))
    for n, spec in enumerate(specs, 1):
        title, _, flags = spec.partition("=")
        flags = (flags or "idle").split(",")
        bucket = "blocked" if "blocked" in flags else "working" if flags[0] == "running" else "review_ready"
        item = session(n, title, flags[0], bucket, "unread" in flags,
                       "disconnected" if "offline" in flags else "connected", updated=stamp)
        known = before.get(title)
        if known and (known["worker_status"], known["status_bucket"]) == (flags[0], bucket):
            item["updated_at"] = known["updated_at"]
        after[title] = item
    with open(state, "w") as f:
        json.dump(after, f)
    Database(root).write("000001.log", log([(idb_key(1), stored(page_data(list(after.values()), now)))], int(now)))


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "test":
        test(sys.argv[2])
    elif len(sys.argv) >= 3 and sys.argv[1] == "write":
        write(sys.argv[2], sys.argv[3:])
    else:
        sys.exit(__doc__)
