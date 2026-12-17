#!/usr/bin/env python3
"""Collect the LightCake (CakeML in HOL Light) result as JSON."""

import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "common"))
from collect_common import (  # noqa: E402
    is_failed as common_is_failed,
    PROMPT,
    STANDARD_AXIOM_COUNT,
    run_collector,
)

# Same markers as common/check-failures.sh, but only at the start of a line
# (after optional "# " toplevel prompts). HOL Light echoes the definitions it
# proves, and the CakeML compiler's definitions contain string literals such as
# "### ERROR: parse error" on indented lines; those are not failures.
SUSPICIOUS_MARKER = re.compile(
    r"^(# )*(error:|exception:|error in included file)", re.IGNORECASE
)
STAGE_LINE = re.compile(
    PROMPT + r"LIGHTCAKE_STAGE_(?P<edge>START|END) check\.ml (?P<time>\d+)\s*$",
    re.MULTILINE,
)
# Lines printed by LightCake's check.ml after it loads make.ml.
NOT_LOADED_LINE = re.compile(PROMPT + r"NOT LOADED (\S+)\s*$", re.MULTILINE)
AXIOMS_LINE = re.compile(PROMPT + r"AXIOMS_COUNT (\d+)\s*$", re.MULTILINE)
HEADLINE_LINE = re.compile(
    PROMPT + r"(?P<name>HEADLINE|HEADLINE_AG32) (?P<ok>true|false)\s*$",
    re.MULTILINE,
)
VERDICT_LINE = re.compile(PROMPT + r"(CHECK_OK|CHECK_FAILED)\s*$", re.MULTILINE)

# HEADLINE covers compilerProof_compile_correct and
# compile_correct_safe_for_space; HEADLINE_AG32 covers ag32_compile_correct.
HEADLINES = {
    "HEADLINE": ["compilerProof_compile_correct", "compile_correct_safe_for_space"],
    "HEADLINE_AG32": ["ag32_compile_correct"],
}
TEST_NAME = "LightCake/check.ml"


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
        "not_loaded": [],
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

    segment = log_text[start.end():end.start() if end else len(log_text)]
    if is_failed(segment):
        problems.append("failure marker in log")

    not_loaded = NOT_LOADED_LINE.findall(segment)
    result["not_loaded"] = not_loaded
    if not_loaded:
        problems.append(f"{len(not_loaded)} file(s) of make.ml not loaded")

    axioms = AXIOMS_LINE.search(segment)
    if axioms is None:
        problems.append("AXIOMS_COUNT not reported")
    else:
        result["axioms_count"] = int(axioms.group(1))
        if result["axioms_count"] != STANDARD_AXIOM_COUNT:
            problems.append(
                f"expected {STANDARD_AXIOM_COUNT} axioms, found {result['axioms_count']}"
            )

    reports = {m.group("name"): m.group("ok") for m in HEADLINE_LINE.finditer(segment)}
    checked = []
    for marker, theorems in HEADLINES.items():
        verdict = reports.get(marker)
        if verdict is None:
            problems.append(f"{marker} not reported")
        elif verdict != "true":
            problems.append(
                f"{marker} false: {', '.join(theorems)} has hypotheses "
                "or an unexpected conclusion"
            )
        else:
            checked.extend(theorems)
    result["theorems"] = checked

    verdict = VERDICT_LINE.search(segment)
    if verdict is None:
        problems.append("CHECK_OK not reported")
    elif verdict.group(1) != "CHECK_OK":
        problems.append("check.ml reported CHECK_FAILED")

    result["status"] = "fail" if problems else "pass"
    return result


def is_failed(text: str) -> bool:
    return common_is_failed(text, SUSPICIOUS_MARKER)


def main() -> int:
    return run_collector(
        sys.argv[1:],
        description="Collect the LightCake result as JSON.",
        key="lightcake",
        display="LightCake",
        default_name="lightcake",
        commit_file="LIGHTCAKE_COMMIT",
        required_file="check.ml",
        evaluate=lambda log_text, log_file: [evaluate(log_text, log_file)],
    )


if __name__ == "__main__":
    sys.exit(main())
