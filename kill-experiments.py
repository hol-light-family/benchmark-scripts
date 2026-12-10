#!/usr/bin/env python3
"""Kill all running holbench experiments (run-all.sh and everything it started).

An experiment is the run-all.sh tracked in holbench_poller's state file, plus
any run-all.sh started by hand. holbench_poller starts run-all.sh in its own
session, so the whole process group is signalled: SIGTERM first, then SIGKILL
for whatever is still alive after --grace seconds. If a run-all.sh is not a
process group leader (e.g. started from an interactive shell), only it and its
descendants are signalled, never the rest of its group.

The poller's state file is left alone. A running poller notices that the run
ended and e-mails the sender that it did not complete.

Usage: kill-experiments.py [--grace 10] [--dry-run]
"""
import argparse
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

HOME = Path.home()
RUN_ALL_PATTERN = r"(^|[ /])run-all\.sh( |$)"


def tracked_pid(state_dir):
    try:
        return int(json.loads((Path(state_dir) / "state.json").read_text())["pid"])
    except (OSError, ValueError, KeyError, TypeError):
        return None


def alive(pid):
    """True if pid exists and is not a zombie."""
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    try:
        return Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[0] != "Z"
    except OSError:
        return True


def process_table():
    """Return {pid: (ppid, pgid)} for all processes."""
    out = subprocess.run(["ps", "-eo", "pid=,ppid=,pgid="], capture_output=True, text=True).stdout
    table = {}
    for line in out.splitlines():
        try:
            pid, ppid, pgid = map(int, line.split())
        except ValueError:
            continue
        table[pid] = (ppid, pgid)
    return table


def find_run_all(state_dir):
    """PIDs of all run-all.sh processes, including the one the poller tracks."""
    pids = set()
    r = subprocess.run(["pgrep", "-f", RUN_ALL_PATTERN], capture_output=True, text=True)
    pids.update(int(p) for p in r.stdout.split())
    pid = tracked_pid(state_dir)
    if pid is not None and alive(pid):
        pids.add(pid)
    pids.discard(os.getpid())
    return sorted(pids)


def descendants(root, table):
    kids = {}
    for pid, (ppid, _) in table.items():
        kids.setdefault(ppid, []).append(pid)
    found, stack = [], [root]
    while stack:
        p = stack.pop()
        found.append(p)
        stack.extend(kids.get(p, []))
    return found


def targets(run_all_pids):
    """Return (groups, pids): process groups to signal, and lone pids to signal."""
    table = process_table()
    groups, pids = set(), set()
    for root in run_all_pids:
        if root not in table:
            continue
        if table[root][1] == root:  # group leader: poller-started, own session
            groups.add(root)
        else:
            pids.update(descendants(root, table))
    return groups, pids


def send(sig, groups, pids):
    for pg in groups:
        try:
            os.killpg(pg, sig)
        except ProcessLookupError:
            pass
    for p in pids:
        try:
            os.kill(p, sig)
        except ProcessLookupError:
            pass


def group_alive(pg):
    return any(pgid == pg for _, pgid in process_table().values())


def remaining(groups, pids):
    return any(group_alive(g) for g in groups) or any(alive(p) for p in pids)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--state-dir", default=str(HOME / ".local/state/holbench-poller"))
    ap.add_argument("--grace", type=float, default=10,
                    help="seconds to wait after SIGTERM before SIGKILL (default 10)")
    ap.add_argument("--dry-run", action="store_true", help="only list what would be killed")
    args = ap.parse_args()

    run_all = find_run_all(args.state_dir)
    if not run_all:
        print("No running experiments.")
        return 0
    groups, pids = targets(run_all)
    print(f"run-all.sh pids: {', '.join(map(str, run_all))}")
    print(f"process groups: {sorted(groups) or '-'}; individual pids: {len(pids)}")
    if args.dry_run:
        print("[dry-run] nothing killed")
        return 0

    send(signal.SIGTERM, groups, pids)
    deadline = time.time() + args.grace
    while time.time() < deadline and remaining(groups, pids):
        time.sleep(0.2)
    if remaining(groups, pids):
        print(f"still running after {args.grace:g}s; sending SIGKILL")
        send(signal.SIGKILL, groups, pids)
        time.sleep(1)
    if remaining(groups, pids):
        print("some processes could not be killed", file=sys.stderr)
        return 1
    print("Killed all experiments.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
