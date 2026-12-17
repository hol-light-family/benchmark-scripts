#!/usr/bin/env python3
"""Collect the catalan-is-irrational HOL Light development result as JSON."""

import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "common"))
from collect_common import (  # noqa: E402
    PROMPT,
    STANDARD_AXIOM_COUNT,
    is_failed,
    run_collector,
)

STAGE_LINE = re.compile(
    PROMPT + r"CATALAN_STAGE_(?P<edge>START|END) make\.ml (?P<time>\d+)\s*$",
    re.MULTILINE,
)
THEOREM_LINE = re.compile(
    PROMPT + r"CATALAN_THEOREM (?P<name>\w+) hypotheses (?P<hyps>\d+) "
    r"conclusion (?P<ok>true|false)\s*$",
    re.MULTILINE,
)
AXIOMS_LINE = re.compile(PROMPT + r"CATALAN_AXIOMS_COUNT (\d+)\s*$", re.MULTILINE)

# Theorems that run.sh checks after loading make.ml.
THEOREMS = [
    "CATALAN_CONSTANT_IRRATIONAL_HEADLINE",
    "CATALAN_CONSTANT_IRRATIONAL",
    "CATALAN_IRRATIONAL",
]
TEST_NAME = "catalan-is-irrational/make.ml"


def evaluate(log_text: str, log_file: Path) -> dict:
    result = {
        "name": TEST_NAME,
        "log_path": str(log_file),
        "status": "missing",
        "elapsed_seconds": None,
        "start_unixtime": None,
        "end_unixtime": None,
        "theorems": [],
        "axioms_count": None,
        "problems": [],
    }
    start = end = None
    for match in STAGE_LINE.finditer(log_text):
        if match.group("edge") == "START" and start is None:
            start = match
        elif match.group("edge") == "END" and start is not None and end is None:
            end = match
    if start is None:
        return result

    result["start_unixtime"] = float(start.group("time"))
    problems = result["problems"]
    if end is None:
        problems.append("session ended before make.ml finished")
    else:
        result["end_unixtime"] = float(end.group("time"))
        result["elapsed_seconds"] = result["end_unixtime"] - result["start_unixtime"]

    # Everything after START: the load itself and the checks that follow it.
    segment = log_text[start.end():]
    if is_failed(segment):
        problems.append("failure marker in log")

    reports = {m.group("name"): m for m in THEOREM_LINE.finditer(segment)}
    checked = []
    for name in THEOREMS:
        report = reports.get(name)
        if report is None:
            problems.append(f"{name} not reported")
        elif report.group("hyps") != "0":
            problems.append(f"{name} has {report.group('hyps')} hypotheses")
        elif report.group("ok") != "true":
            problems.append(f"{name} has an unexpected conclusion")
        else:
            checked.append(name)
    result["theorems"] = checked

    axioms = AXIOMS_LINE.search(segment)
    if axioms is None:
        problems.append("CATALAN_AXIOMS_COUNT not reported")
    else:
        result["axioms_count"] = int(axioms.group(1))
        if result["axioms_count"] != STANDARD_AXIOM_COUNT:
            problems.append(
                f"expected {STANDARD_AXIOM_COUNT} axioms, found {result['axioms_count']}"
            )

    result["status"] = "fail" if problems else "pass"
    return result


def main() -> int:
    return run_collector(
        sys.argv[1:],
        description="Collect the catalan-is-irrational development result as JSON.",
        key="catalan_is_irrational",
        display="catalan-is-irrational",
        default_name="catalan-is-irrational",
        commit_file="CATALAN_IS_IRRATIONAL_COMMIT",
        required_file="make.ml",
        evaluate=lambda log_text, log_file: [evaluate(log_text, log_file)],
    )


if __name__ == "__main__":
    sys.exit(main())
