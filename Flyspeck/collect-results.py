#!/usr/bin/env python3
"""Collect the full Flyspeck HOL Light sequence result as JSON."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "common"))
from collect_common import (  # noqa: E402
    is_failed,
    parse_overall_timing,
    run_collector,
)

COMPLETION_MARKER = "FLYSPECK_BUILD_SEQUENCE_FULL_COMPLETED"


def evaluate(log_text: str, log_file: Path) -> list:
    if log_file.is_file():
        status = (
            "pass"
            if COMPLETION_MARKER in log_text and not is_failed(log_text)
            else "fail"
        )
    else:
        status = "missing"
    return [
        {
            "name": "Flyspeck/Build.build_sequence_full",
            "log_path": str(log_file),
            "status": status,
            **parse_overall_timing(log_text),
        }
    ]


def main() -> int:
    return run_collector(
        sys.argv[1:],
        description="Collect the full Flyspeck sequence result as JSON.",
        key="flyspeck",
        display="Flyspeck",
        default_name="flyspeck",
        commit_file="FLYSPECK_COMMIT",
        required_file="load_flyspeck.ml",
        evaluate=evaluate,
        top_level_timing=False,
    )


if __name__ == "__main__":
    sys.exit(main())
