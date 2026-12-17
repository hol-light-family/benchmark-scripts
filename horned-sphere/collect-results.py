#!/usr/bin/env python3
"""Collect the Horned_Sphere HOL Light development result as JSON."""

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
    PROMPT + r"HORNED_STAGE_(?P<edge>START|END) check\.ml (?P<time>\d+)\s*$",
    re.MULTILINE,
)
THEOREM_LINE = re.compile(
    PROMPT + r"(?P<name>THEOREM_\d+_\d+) +hypotheses (?P<hyps>\d+)  "
    r"conclusion as stated in check\.ml: (?P<ok>true|false)\s*$",
    re.MULTILINE,
)
AXIOMS_LINE = re.compile(PROMPT + r"AXIOMS_COUNT (\d+)\s*$", re.MULTILINE)

# Theorems that check.ml reports, and that run.sh requires.
THEOREMS = [
    "THEOREM_5_12",
    "THEOREM_2_6",
    "THEOREM_3_10",
    "THEOREM_3_11",
    "THEOREM_3_12",
    "THEOREM_4_3",
    "THEOREM_5_11",
]
DONE_LINE = re.compile(PROMPT + r"HORNED_SPHERE_CHECK_DONE\s*$", re.MULTILINE)
TEST_NAME = "Horned_Sphere/check.ml"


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
        problems.append("session ended before check.ml finished")
    else:
        result["end_unixtime"] = float(end.group("time"))
        result["elapsed_seconds"] = result["end_unixtime"] - result["start_unixtime"]

    # Everything after START: the load and the reports check.ml prints.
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
        problems.append("AXIOMS_COUNT not reported")
    else:
        result["axioms_count"] = int(axioms.group(1))
        if result["axioms_count"] != STANDARD_AXIOM_COUNT:
            problems.append(
                f"expected {STANDARD_AXIOM_COUNT} axioms, found {result['axioms_count']}"
            )

    if DONE_LINE.search(segment) is None:
        problems.append("HORNED_SPHERE_CHECK_DONE not reported")

    result["status"] = "fail" if problems else "pass"
    return result


def main() -> int:
    return run_collector(
        sys.argv[1:],
        description="Collect the Horned_Sphere development result as JSON.",
        key="horned_sphere",
        display="Horned_Sphere",
        default_name="Horned_Sphere",
        commit_file="HORNED_SPHERE_COMMIT",
        required_file="check.ml",
        evaluate=lambda log_text, log_file: [evaluate(log_text, log_file)],
    )


if __name__ == "__main__":
    sys.exit(main())
