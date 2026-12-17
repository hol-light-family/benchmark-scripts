"""Shared parts of the benchmarks' collect-results.py scripts.

Every collector reads one run log and writes one JSON report with the same
layout (the project and HOL Light directories and commits, the machine, the
counts, the timing, the peak memory, and a list of tests). A collector
supplies what is specific to its benchmark: how a log becomes a list of tests
(`evaluate`), and a few names. `run_collector` does the rest.
"""

import argparse
import json
import re
import sys
from pathlib import Path

from commit_info import resolve_commit
from machine_info import collect_machine_info
from peak_memory import peak_memory_info

# Same markers as common/check-failures.sh.
SUSPICIOUS_MARKER = re.compile(
    r"error:|exception:|error in included file", re.IGNORECASE
)
BENIGN_MARKER = re.compile(r"^### Error: skip", re.IGNORECASE)
# The "Running time" line that every run.sh appends to its log.
TIME_LINE = re.compile(
    r"^Running time:\s*(?P<elapsed>\d+(?:\.\d+)?)\s*sec,\s*"
    r"Start unixtime:\s*(?P<start>\d+(?:\.\d+)?)\s*,\s*"
    r"End unixtime:\s*(?P<end>\d+(?:\.\d+)?)\s*$",
    re.MULTILINE,
)
# The OCaml toplevel prompt may precede output that starts a phrase.
PROMPT = r"^(?:# )*"
# The only axioms of a HOL Light session: ETA_AX, SELECT_AX, INFINITY_AX.
STANDARD_AXIOM_COUNT = 3


def is_failed(text: str, suspicious=SUSPICIOUS_MARKER) -> bool:
    """True if a line of the text has a failure marker that is not benign."""
    for line in text.splitlines():
        if suspicious.search(line) and not BENIGN_MARKER.search(line):
            return True
    return False


def parse_overall_timing(log_text: str) -> dict:
    """Elapsed seconds and start/end Unix times from the last "Running time" line."""
    match = None
    for candidate in TIME_LINE.finditer(log_text):
        match = candidate
    if match is None:
        return {"elapsed_seconds": None, "start_unixtime": None, "end_unixtime": None}
    return {
        "elapsed_seconds": float(match.group("elapsed")),
        "start_unixtime": float(match.group("start")),
        "end_unixtime": float(match.group("end")),
    }


def parse_args(argv, *, description, key, display, default_name):
    parser = argparse.ArgumentParser(description=description)
    parser.add_argument(f"{key}_dir", help=f"path to the {display} checkout")
    parser.add_argument(
        "log_file",
        nargs="?",
        help=f"run log (default: <workspace dir>/{default_name}-run.log)",
    )
    parser.add_argument(
        "--hol-light-dir",
        help="HOL Light checkout used for the run "
             "(default: sibling <workspace dir>/hol-light)",
    )
    parser.add_argument(
        "-o",
        "--output",
        help=f"JSON output path (default: <workspace dir>/{default_name}-results.json)",
    )
    parser.add_argument(
        "--no-write",
        action="store_true",
        help="do not write a JSON file, only print to stdout",
    )
    return parser.parse_args(argv)


def run_collector(
    argv,
    *,
    description: str,
    key: str,
    display: str,
    default_name: str,
    commit_file: str,
    required_file: str,
    evaluate,
    top_level_timing: bool = True,
) -> int:
    """Collect one benchmark's report. Returns the exit status.

    key            prefix of the report's "<key>_dir" and "<key>_commit" fields
                   and of the positional argument ("fermat", "navier_stokes").
    display        the project's name in messages.
    default_name   default log and report names: "<name>-run.log" and
                   "<name>-results.json" in the workspace directory.
    commit_file    marker file that records the project's commit.
    required_file  file that must be in the project directory.
    evaluate       function (log text, log file path) -> list of test dicts.
                   Each test has a "status" of pass, fail, skip, or missing.
    top_level_timing  also write start_unixtime and end_unixtime at the top
                   level of the report.
    """
    args = parse_args(
        argv, description=description, key=key, display=display, default_name=default_name
    )
    project_dir = Path(getattr(args, f"{key}_dir")).resolve()
    workspace_dir = project_dir.parent
    hol_light_dir = (
        Path(args.hol_light_dir).resolve()
        if args.hol_light_dir
        else workspace_dir / "hol-light"
    )
    log_file = (
        Path(args.log_file).resolve()
        if args.log_file
        else workspace_dir / f"{default_name}-run.log"
    )

    if not (project_dir / required_file).is_file():
        print(f"{project_dir} does not contain {required_file}", file=sys.stderr)
        return 1
    if not hol_light_dir.is_dir():
        print(f"HOL Light directory does not exist: {hol_light_dir}", file=sys.stderr)
        return 1

    try:
        project_commit = resolve_commit(project_dir, commit_file)
        hol_light_commit = resolve_commit(hol_light_dir, "HOL_LIGHT_COMMIT")
    except RuntimeError as error:
        print(error, file=sys.stderr)
        return 1

    log_text = log_file.read_text(errors="replace") if log_file.is_file() else ""
    timing = parse_overall_timing(log_text)
    tests = evaluate(log_text, log_file)

    counts = {"pass": 0, "fail": 0, "skip": 0, "missing": 0}
    for test in tests:
        counts[test["status"]] += 1

    output = {
        f"{key}_dir": str(project_dir),
        f"{key}_commit": project_commit,
        "hol_light_dir": str(hol_light_dir),
        "hol_light_commit": hol_light_commit,
        "log_file": str(log_file),
        "machine": collect_machine_info(),
        "total": len(tests),
        "counts": counts,
        "total_elapsed_seconds": timing["elapsed_seconds"] or 0,
        **peak_memory_info(log_file),
        **(
            {
                "start_unixtime": timing["start_unixtime"],
                "end_unixtime": timing["end_unixtime"],
            }
            if top_level_timing
            else {}
        ),
        "tests": tests,
    }

    text = json.dumps(output, indent=2) + "\n"
    sys.stdout.write(text)
    if not args.no_write:
        output_path = (
            Path(args.output).resolve()
            if args.output
            else workspace_dir / f"{default_name}-results.json"
        )
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_text(text)
        print(f"Wrote {output_path}", file=sys.stderr)

    return 0 if counts["fail"] == 0 and counts["missing"] == 0 else 1
