#!/usr/bin/env python3
"""Collect the Navier_Stokes HOL Light development and audit results as JSON."""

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
    PROMPT + r"NAVIER_STOKES_STAGE_(?P<edge>START|END) (?P<name>\S+) (?P<time>\d+)\s*$",
    re.MULTILINE,
)

# Theorems that check.ml reports with "hypotheses N  conclusion is S: B".
HEADLINE_THEOREMS = [
    "NS_BREAKDOWN_PERIODIC",
    "NS_BREAKDOWN_R3",
    "NS_THEOREM_1_1_FULL",
    "NS_THEOREM_1_1",
    "NS_THEOREM_3_1_HEAT",
    "NS_THEOREM_3_1",
]
# Theorems that audit/check.ml reports with "hypotheses N  conclusion...: B".
AUDIT_THEOREMS = [
    "CLAY_BLIND_C_PROVED",
    "CLAY_BLIND_D_PROVED",
    "NS_CLAY_C_EQUIV_BLIND",
    "NS_CLAY_D_EQUIV_BLIND",
]

STAGES = [
    {
        "name": "check.ml",
        "done_marker": "NAVIER_STOKES_CHECK_DONE",
        "theorems": HEADLINE_THEOREMS,
        "hypothesis_only": ["NS_HEAT_SWIRL_PDE"],
        "sanity": False,
    },
    {
        "name": "audit/check.ml",
        "done_marker": "NAVIER_STOKES_AUDIT_CHECK_DONE",
        "theorems": AUDIT_THEOREMS,
        "hypothesis_only": [],
        "sanity": True,
    },
]


def stage_segment(log_text: str, name: str):
    """Return (segment text, start time, end time) for one stage.

    The segment runs from the stage's START marker to its END marker, or to the
    end of the log if the session died before printing END. Returns None if
    the stage never started.
    """
    start = end = None
    for match in STAGE_LINE.finditer(log_text):
        if match.group("name") != name:
            continue
        if match.group("edge") == "START" and start is None:
            start = match
        elif match.group("edge") == "END" and start is not None and end is None:
            end = match
    if start is None:
        return None
    segment = log_text[start.end():end.start() if end else len(log_text)]
    return (
        segment,
        float(start.group("time")),
        float(end.group("time")) if end else None,
    )


def theorem_report(segment: str, name: str):
    """Return (hypotheses, conclusion_ok) for a reported theorem, or None."""
    match = re.search(
        PROMPT + re.escape(name)
        + r"\s+hypotheses (\d+)(?:\s+conclusion[^:\n]*: (true|false))?\s*$",
        segment,
        re.MULTILINE,
    )
    if match is None:
        return None
    return int(match.group(1)), match.group(2) in (None, "true")


def evaluate_stage(log_text: str, stage: dict, log_file: Path) -> dict:
    result = {
        "name": f"Navier_Stokes/{stage['name']}",
        "log_path": str(log_file),
        "status": "missing",
        "elapsed_seconds": None,
        "start_unixtime": None,
        "end_unixtime": None,
        "theorems": [],
        "axioms_count": None,
        "problems": [],
    }
    found = stage_segment(log_text, stage["name"])
    if found is None:
        return result
    segment, start_time, end_time = found
    result["start_unixtime"] = start_time
    result["end_unixtime"] = end_time
    if end_time is not None:
        result["elapsed_seconds"] = end_time - start_time

    problems = result["problems"]
    if end_time is None:
        problems.append("session ended before the stage finished")
    if not re.search(PROMPT + re.escape(stage["done_marker"]) + r"\s*$",
                     segment, re.MULTILINE):
        problems.append(f"missing {stage['done_marker']}")
    if is_failed(segment):
        problems.append("failure marker in log")

    checked = []
    for name in stage["theorems"] + stage["hypothesis_only"]:
        report = theorem_report(segment, name)
        if report is None:
            problems.append(f"{name} not reported")
        elif report[0] != 0:
            problems.append(f"{name} has {report[0]} hypotheses")
        elif not report[1]:
            problems.append(f"{name} has an unexpected conclusion")
        else:
            checked.append(name)

    if stage["sanity"]:
        sanity = re.findall(
            PROMPT + r"(NS_SANITY_\w+)\s+hypotheses (\d+)\s*$", segment, re.MULTILINE
        )
        expected = re.search(PROMPT + r"SANITY_THEOREMS (\d+)\s*$", segment, re.MULTILINE)
        bad = [name for name, hyps in sanity if hyps != "0"]
        if bad:
            problems.append(f"sanity theorems with hypotheses: {', '.join(bad)}")
        if expected is None or int(expected.group(1)) != len(sanity) or not sanity:
            problems.append("sanity theorem count mismatch")
        checked.extend(name for name, hyps in sanity if hyps == "0")

    axioms = re.search(PROMPT + r"AXIOMS_COUNT (\d+)\s*$", segment, re.MULTILINE)
    if axioms is None:
        problems.append("AXIOMS_COUNT not reported")
    else:
        result["axioms_count"] = int(axioms.group(1))
        if result["axioms_count"] != STANDARD_AXIOM_COUNT:
            problems.append(
                f"expected {STANDARD_AXIOM_COUNT} axioms, found {result['axioms_count']}"
            )

    result["theorems"] = checked
    result["status"] = "fail" if problems else "pass"
    return result


def main() -> int:
    return run_collector(
        sys.argv[1:],
        description="Collect the Navier_Stokes development and audit results as JSON.",
        key="navier_stokes",
        display="Navier_Stokes",
        default_name="navier-stokes",
        commit_file="NAVIER_STOKES_COMMIT",
        required_file="check.ml",
        evaluate=lambda log_text, log_file: [
            evaluate_stage(log_text, stage, log_file) for stage in STAGES
        ],
    )


if __name__ == "__main__":
    sys.exit(main())
