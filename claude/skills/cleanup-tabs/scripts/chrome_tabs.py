#!/usr/bin/env python3
"""List and close Google Chrome tabs with tab-group and last-active metadata.

AppleScript sees every open tab but knows nothing about tab groups or when a
tab was last used. Chrome records both in its SNSS session log
(Default/Sessions/Session_*), so this script replays that log and joins it to
the live AppleScript tab list on tab id. The session log is flushed a few
seconds behind the browser, so a tab opened moments ago may have no metadata.

Usage:
  chrome_tabs.py list [--check-prs]    JSON array of open tabs on stdout
  chrome_tabs.py close ID [ID ...]     close tabs by AppleScript tab id and
                                       append them to the closed-tabs log
"""

import datetime as dt
import json
import os
import re
import struct
import subprocess
import sys
from pathlib import Path

PROFILE_DIR = Path(
    os.environ.get(
        "CHROME_PROFILE_DIR",
        Path.home() / "Library/Application Support/Google/Chrome/Default",
    )
)
CLOSED_LOG_DIR = Path.home() / ".cache/cleanup-tabs"

# SNSS command ids (components/sessions/core/session_service_commands.cc).
CMD_SET_TAB_WINDOW = 0
CMD_SET_TAB_INDEX_IN_WINDOW = 2
CMD_UPDATE_TAB_NAVIGATION = 6
CMD_SET_SELECTED_NAVIGATION_INDEX = 7
CMD_SET_PINNED_STATE = 12
CMD_TAB_CLOSED = 16
CMD_WINDOW_CLOSED = 17
CMD_LAST_ACTIVE_TIME = 21
CMD_SET_TAB_GROUP = 25
CMD_SET_TAB_GROUP_METADATA2 = 27

# base::Time counts microseconds from 1601-01-01 UTC.
WINDOWS_EPOCH_OFFSET_US = 11_644_473_600 * 1_000_000


def chrome_time_to_iso(us):
    if not us:
        return None
    secs = (us - WINDOWS_EPOCH_OFFSET_US) / 1_000_000
    try:
        return dt.datetime.fromtimestamp(secs, dt.timezone.utc).isoformat()
    except (OverflowError, OSError, ValueError):
        return None


class Pickle:
    """Reader for base::Pickle payloads: uint32 size header, 4-byte aligned fields."""

    def __init__(self, data):
        self.data = data
        self.pos = 4

    def _align(self):
        self.pos = (self.pos + 3) & ~3

    def int32(self):
        (v,) = struct.unpack_from("<i", self.data, self.pos)
        self.pos += 4
        return v

    def uint64(self):
        (v,) = struct.unpack_from("<Q", self.data, self.pos)
        self.pos += 8
        return v

    def string(self):
        n = self.int32()
        s = self.data[self.pos : self.pos + n].decode("utf-8", "replace")
        self.pos += n
        self._align()
        return s

    def string16(self):
        n = self.int32()
        s = self.data[self.pos : self.pos + 2 * n].decode("utf-16-le", "replace")
        self.pos += 2 * n
        self._align()
        return s


def latest_session_file():
    files = sorted(
        (PROFILE_DIR / "Sessions").glob("Session_*"), key=lambda p: p.stat().st_mtime
    )
    if not files:
        raise SystemExit(f"No Session_* file under {PROFILE_DIR / 'Sessions'}")
    return files[-1]


def parse_session(path):
    data = path.read_bytes()
    if data[:4] != b"SNSS":
        raise SystemExit(f"{path} is not an SNSS file")
    pos = 8
    tabs = {}
    groups = {}
    closed_windows = set()

    def tab(tid):
        return tabs.setdefault(tid, {"navs": {}, "selected_nav": None})

    while pos + 2 <= len(data):
        (size,) = struct.unpack_from("<H", data, pos)
        pos += 2
        if size == 0 or pos + size > len(data):
            break
        cmd = data[pos]
        body = data[pos + 1 : pos + size]
        pos += size
        try:
            if cmd == CMD_SET_TAB_WINDOW:
                win, tid = struct.unpack_from("<ii", body)
                tab(tid)["window"] = win
            elif cmd == CMD_SET_TAB_INDEX_IN_WINDOW:
                tid, idx = struct.unpack_from("<ii", body)
                tab(tid)["index"] = idx
            elif cmd == CMD_UPDATE_TAB_NAVIGATION:
                p = Pickle(body)
                tid, nav_idx = p.int32(), p.int32()
                url, title = p.string(), p.string16()
                tab(tid)["navs"][nav_idx] = (url, title)
            elif cmd == CMD_SET_SELECTED_NAVIGATION_INDEX:
                tid, idx = struct.unpack_from("<ii", body)
                tab(tid)["selected_nav"] = idx
            elif cmd == CMD_SET_PINNED_STATE:
                tid, pinned = struct.unpack_from("<i?", body)
                tab(tid)["pinned"] = pinned
            elif cmd == CMD_TAB_CLOSED:
                (tid,) = struct.unpack_from("<i", body)
                tabs.pop(tid, None)
            elif cmd == CMD_WINDOW_CLOSED:
                (win,) = struct.unpack_from("<i", body)
                closed_windows.add(win)
            elif cmd == CMD_LAST_ACTIVE_TIME:
                (tid,) = struct.unpack_from("<i", body)
                (t,) = struct.unpack_from("<q", body, 8)
                tab(tid)["last_active_us"] = t
            elif cmd == CMD_SET_TAB_GROUP:
                (tid,) = struct.unpack_from("<i", body)
                hi, lo = struct.unpack_from("<QQ", body, 8)
                (has_group,) = struct.unpack_from("<?", body, 24)
                tab(tid)["group"] = f"{hi:016x}{lo:016x}" if has_group else None
            elif cmd == CMD_SET_TAB_GROUP_METADATA2:
                p = Pickle(body)
                hi, lo = p.uint64(), p.uint64()
                groups[f"{hi:016x}{lo:016x}"] = p.string16()
        except struct.error:
            continue

    for t in tabs.values():
        t["group_title"] = groups.get(t.get("group")) if t.get("group") else None
    return {tid: t for tid, t in tabs.items() if t.get("window") not in closed_windows}


def applescript_tabs():
    script = r'''
set out to ""
set TB to character id 9
set LF to character id 10
tell application "Google Chrome"
  repeat with w in windows
    set wid to id of w
    set i to 0
    repeat with t in tabs of w
      set i to i + 1
      set out to out & (wid as text) & TB & (i as text) & TB & ((id of t) as text) & TB & (URL of t) & TB & (title of t) & LF
    end repeat
  end repeat
end tell
return out
'''
    res = subprocess.run(["osascript", "-e", script], capture_output=True, text=True)
    if res.returncode != 0:
        raise SystemExit(f"osascript failed: {res.stderr.strip()}")
    rows = []
    for line in res.stdout.splitlines():
        parts = line.split("\t", 4)
        if len(parts) == 5:
            wid, idx, tid, url, title = parts
            rows.append(
                {"window_id": int(wid), "position": int(idx), "id": int(tid),
                 "url": url, "title": title}
            )
    return rows


PR_RE = re.compile(r"^https://github\.com/([^/]+/[^/]+)/pull/(\d+)")


def pr_states(urls):
    states = {}
    for url in urls:
        m = PR_RE.match(url)
        if not m or (m.group(1), m.group(2)) in states:
            continue
        res = subprocess.run(
            ["gh", "pr", "view", m.group(2), "-R", m.group(1), "--json", "state",
             "-q", ".state"],
            capture_output=True, text=True,
        )
        states[(m.group(1), m.group(2))] = (
            res.stdout.strip() if res.returncode == 0 else f"unknown: {res.stderr.strip()[:80]}"
        )
    return states


def cmd_list(check_prs):
    session_file = latest_session_file()
    session = parse_session(session_file)
    now = dt.datetime.now(dt.timezone.utc)
    rows = applescript_tabs()
    prs = pr_states(r["url"] for r in rows) if check_prs else {}
    for r in rows:
        s = session.get(r["id"])
        r["in_session_file"] = s is not None
        s = s or {}
        r["group"] = s.get("group_title") or (s.get("group") and "(untitled group)") or None
        r["pinned"] = bool(s.get("pinned"))
        last = chrome_time_to_iso(s.get("last_active_us"))
        r["last_active"] = last
        r["idle_days"] = (
            round((now - dt.datetime.fromisoformat(last)).total_seconds() / 86400, 1)
            if last else None
        )
        m = PR_RE.match(r["url"])
        if m and check_prs:
            r["pr_state"] = prs.get((m.group(1), m.group(2)))
    json.dump({"session_file": str(session_file), "tabs": rows}, sys.stdout, indent=1)
    print()


def cmd_close(ids):
    wanted = set(ids)
    rows = [r for r in applescript_tabs() if r["id"] in wanted]
    missing = wanted - {r["id"] for r in rows}
    for r in rows:
        subprocess.run(
            ["osascript", "-e",
             f'tell application "Google Chrome" to close (tab id {r["id"]} of window id {r["window_id"]})'],
            capture_output=True, text=True,
        )
    CLOSED_LOG_DIR.mkdir(parents=True, exist_ok=True)
    log = CLOSED_LOG_DIR / f"closed-{dt.datetime.now():%Y%m%d-%H%M%S}.json"
    log.write_text(json.dumps(rows, indent=1))
    print(json.dumps({"closed": len(rows), "missing_ids": sorted(missing), "log": str(log)}))


def main(argv):
    if len(argv) >= 1 and argv[0] == "list":
        cmd_list("--check-prs" in argv[1:])
    elif len(argv) >= 2 and argv[0] == "close":
        cmd_close([int(a) for a in argv[1:]])
    else:
        print(__doc__, file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main(sys.argv[1:])
