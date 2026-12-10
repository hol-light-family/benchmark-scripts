"""Shared peak-memory extraction for benchmark result reports.

common/peak-memory.sh writes lines such as

    PEAK_MEMORY_BYTES 8123456789 (cgroup)

into a benchmark's log, or into $PEAK_MEMORY_FILE. A benchmark may write
several (SquarePacking runs one command per case, s2n-bignum one per make
phase); the report carries the largest.
"""

import re
from pathlib import Path

PEAK_LINE = re.compile(
    r"^PEAK_MEMORY_BYTES (\d+) \((cgroup|max-rss)\)$", re.MULTILINE
)


def peak_memory_info(*paths) -> dict:
    """Return the report fields for the largest peak found in the given files.

    Missing or unreadable files are skipped. When no measurement exists, every
    field is null so that consumers can tell "not measured" from zero.
    """
    best = None
    for path in paths:
        try:
            text = Path(path).read_text(errors="replace")
        except OSError:
            continue
        for match in PEAK_LINE.finditer(text):
            value = (int(match.group(1)), match.group(2))
            if best is None or value[0] > best[0]:
                best = value
    if best is None:
        return {
            "peak_memory_bytes": None,
            "peak_memory_gib": None,
            "peak_memory_method": None,
        }
    return {
        "peak_memory_bytes": best[0],
        "peak_memory_gib": round(best[0] / 1024**3, 2),
        "peak_memory_method": best[1],
    }
