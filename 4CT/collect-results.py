#!/usr/bin/env python3
"""Collect the parallel HOL Light 4CT benchmark result as JSON."""

import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "common"))
from collect_common import is_failed, parse_overall_timing as parse_timing  # noqa: E402
from commit_info import resolve_commit  # noqa: E402
from machine_info import collect_machine_info  # noqa: E402
from peak_memory import peak_memory_info  # noqa: E402

DOMAINS_LINE = re.compile(r"^FOURCOLOR_DOMAINS:\s*(\d+)\s*$", re.MULTILINE)
COMPLETION_MARKER = "FOUR_COLOR_THEOREMS_COMPLETED"
REQUIRED_THEOREMS = ["FOUR_COLOR", "FOUR_COLOR_PLANAR_GRAPH", "FOUR_COLOR_MAP"]


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Collect the parallel HOL Light 4CT result as JSON."
    )
    parser.add_argument("hol_light_dir", help="path to the HOL Light checkout")
    parser.add_argument(
        "log_file",
        nargs="?",
        help="4CT run log (default: <workspace dir>/4ct-run.log)",
    )
    parser.add_argument(
        "-o",
        "--output",
        help="JSON output path (default: <workspace dir>/4ct-results.json)",
    )
    parser.add_argument(
        "--no-write",
        action="store_true",
        help="do not write a JSON file, only print to stdout",
    )
    return parser.parse_args(argv)


def main() -> int:
    args = parse_args(sys.argv[1:])
    hol_light_dir = Path(args.hol_light_dir).resolve()
    workspace_dir = hol_light_dir.parent
    log_file = (
        Path(args.log_file).resolve()
        if args.log_file
        else workspace_dir / "4ct-run.log"
    )

    if not (hol_light_dir / "4CT" / "Makefile").is_file():
        print(f"{hol_light_dir} does not contain 4CT/Makefile", file=sys.stderr)
        return 1

    try:
        hol_light_commit = resolve_commit(hol_light_dir, "HOL_LIGHT_COMMIT")
    except RuntimeError as error:
        print(error, file=sys.stderr)
        return 1

    if log_file.is_file():
        log_text = log_file.read_text(errors="replace")
        timing = parse_timing(log_text)
        theorem_names = [
            name for name in REQUIRED_THEOREMS
            if re.search(rf"^val {re.escape(name)} : thm", log_text, re.MULTILINE)
        ]
        if (
            COMPLETION_MARKER not in log_text
            or is_failed(log_text)
            or len(theorem_names) != len(REQUIRED_THEOREMS)
        ):
            status = "fail"
        else:
            status = "pass"
        domains_match = DOMAINS_LINE.search(log_text)
        domains = int(domains_match.group(1)) if domains_match else None
    else:
        timing = parse_timing("")
        theorem_names = []
        domains = None
        status = "missing"

    test = {
        "name": "4CT/four_color",
        "log_path": str(log_file),
        "status": status,
        **timing,
        "domains": domains,
        "theorems": theorem_names,
    }
    counts = {"pass": 0, "fail": 0, "skip": 0, "missing": 0}
    counts[status] = 1

    output = {
        "hol_light_dir": str(hol_light_dir),
        "hol_light_commit": hol_light_commit,
        "log_file": str(log_file),
        "machine": collect_machine_info(),
        "total": 1,
        "counts": counts,
        "total_elapsed_seconds": timing["elapsed_seconds"] or 0,
        **peak_memory_info(log_file),
        "tests": [test],
    }

    text = json.dumps(output, indent=2) + "\n"
    sys.stdout.write(text)
    if not args.no_write:
        output_path = (
            Path(args.output).resolve()
            if args.output
            else workspace_dir / "4ct-results.json"
        )
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_text(text)
        print(f"Wrote {output_path}", file=sys.stderr)

    return 0 if status == "pass" else 1


if __name__ == "__main__":
    sys.exit(main())
