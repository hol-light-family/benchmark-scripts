#!/usr/bin/env python3
"""Collect the SquarePacking (s(n) for n = 5, 10, 12) build results as JSON."""

import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "common"))
from commit_info import resolve_commit  # noqa: E402
from machine_info import collect_machine_info  # noqa: E402
from peak_memory import peak_memory_info  # noqa: E402

TIME_LINE = re.compile(
    r"^Running time:\s*(?P<elapsed>\d+(?:\.\d+)?)\s*sec,\s*"
    r"Start unixtime:\s*(?P<start>\d+(?:\.\d+)?)\s*,\s*"
    r"End unixtime:\s*(?P<end>\d+(?:\.\d+)?)\s*$",
    re.MULTILINE,
)
START_LINE = re.compile(r"^SQUARE_STAGE_START (?P<case>n\d+) (?P<time>\d+)\s*$", re.MULTILINE)
END_LINE = re.compile(
    r"^SQUARE_STAGE_END (?P<case>n\d+) (?P<time>\d+) status (?P<status>\d+)\s*$", re.MULTILINE
)
# The headline values, for the report (statement.ml checks the theorems themselves).
VALUES = {
    "n5": "&2 + sqrt(&2) / &2",
    "n10": "&3 + sqrt(&2) / &2",
    "n12": "&4",
}
CASES = ["n5", "n10", "n12"]


def parse_overall_timing(log_text: str) -> dict:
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


def evaluate(case: str, log_text: str, root: Path) -> dict:
    n = case[1:]
    result = {
        "name": f"SquarePacking/{case}/make.ml",
        "log_path": str(root / case / "make.log"),
        "status": "missing",
        "elapsed_seconds": None,
        "start_unixtime": None,
        "end_unixtime": None,
        "theorems": [],
        "problems": [],
    }
    start = next((m for m in START_LINE.finditer(log_text) if m.group("case") == case), None)
    if start is None:
        return result
    result["start_unixtime"] = float(start.group("time"))
    end = next((m for m in END_LINE.finditer(log_text, start.end()) if m.group("case") == case), None)
    problems = result["problems"]
    if end is None:
        problems.append("the run ended before the build finished")
        segment = log_text[start.end():]
    else:
        result["end_unixtime"] = float(end.group("time"))
        result["elapsed_seconds"] = result["end_unixtime"] - result["start_unixtime"]
        segment = log_text[start.end():end.start()]
        if end.group("status") != "0":
            problems.append(f"shared/build.sh exited with status {end.group('status')}")
    checked = re.search(
        rf"^n={n} STATEMENT CHECKED: \|- square_packing_side {n} = (?P<value>.*?) "
        r"\(no hypotheses; axioms: INFINITY_AX, SELECT_AX, ETA_AX only\)\s*$",
        segment, re.MULTILINE)
    if checked is None:
        problems.append("no STATEMENT CHECKED line")
    elif checked.group("value").strip() != VALUES.get(case, checked.group("value").strip()):
        problems.append(f"unexpected value {checked.group('value')}")
    else:
        result["theorems"] = [f"SQUARE_PACKING_SIDE_{n}", f"PACKS_{n}"]
    if not re.search(rf"^BUILD OK: {case}/make\.log\s*$", segment, re.MULTILINE):
        problems.append("no BUILD OK line")
    result["status"] = "fail" if problems else "pass"
    return result


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Collect the SquarePacking build results as JSON."
    )
    parser.add_argument("square_packing_dir", help="path to the SquarePacking checkout")
    parser.add_argument(
        "log_file", nargs="?",
        help="run log (default: <workspace dir>/square-packing-run.log)",
    )
    parser.add_argument(
        "--hol-light-dir",
        help="HOL Light checkout used for the run (default: sibling <workspace dir>/hol-light)",
    )
    parser.add_argument(
        "-o", "--output",
        help="JSON output path (default: <workspace dir>/square-packing-results.json)",
    )
    parser.add_argument(
        "--no-write", action="store_true", help="do not write a JSON file, only print to stdout"
    )
    return parser.parse_args(argv)


def main() -> int:
    args = parse_args(sys.argv[1:])
    root = Path(args.square_packing_dir).resolve()
    workspace_dir = root.parent
    hol_light_dir = (
        Path(args.hol_light_dir).resolve() if args.hol_light_dir else workspace_dir / "hol-light"
    )
    log_file = (
        Path(args.log_file).resolve() if args.log_file
        else workspace_dir / "square-packing-run.log"
    )
    if not (root / "shared" / "build.sh").is_file():
        print(f"{root} does not contain shared/build.sh", file=sys.stderr)
        return 1
    if not hol_light_dir.is_dir():
        print(f"HOL Light directory does not exist: {hol_light_dir}", file=sys.stderr)
        return 1
    try:
        square_packing_commit = resolve_commit(root, "SQUARE_PACKING_COMMIT")
        hol_light_commit = resolve_commit(hol_light_dir, "HOL_LIGHT_COMMIT")
    except RuntimeError as error:
        print(error, file=sys.stderr)
        return 1

    log_text = log_file.read_text(errors="replace") if log_file.is_file() else ""
    timing = parse_overall_timing(log_text)
    tests = [evaluate(case, log_text, root) for case in CASES]
    counts = {"pass": 0, "fail": 0, "skip": 0, "missing": 0}
    for test in tests:
        counts[test["status"]] += 1

    output = {
        "square_packing_dir": str(root),
        "square_packing_commit": square_packing_commit,
        "hol_light_dir": str(hol_light_dir),
        "hol_light_commit": hol_light_commit,
        "log_file": str(log_file),
        "machine": collect_machine_info(),
        "total": len(tests),
        "counts": counts,
        "total_elapsed_seconds": timing["elapsed_seconds"] or 0,
        **peak_memory_info(log_file),
        "start_unixtime": timing["start_unixtime"],
        "end_unixtime": timing["end_unixtime"],
        "tests": tests,
    }
    text = json.dumps(output, indent=2) + "\n"
    sys.stdout.write(text)
    if not args.no_write:
        output_path = (
            Path(args.output).resolve() if args.output
            else workspace_dir / "square-packing-results.json"
        )
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_text(text)
        print(f"Wrote {output_path}", file=sys.stderr)
    return 0 if counts["fail"] == 0 and counts["missing"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
