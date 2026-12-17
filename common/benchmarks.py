"""Read benchmarks.tsv, the list of benchmarks (see the header of that file).

    import sys
    sys.path.insert(0, "<benchmark-scripts>/common")
    import benchmarks
    for b in benchmarks.load("<benchmark-scripts>"):
        print(b.name, b.report_label, b.phase)
"""

import csv
import re
from dataclasses import dataclass
from pathlib import Path

FILE_NAME = "benchmarks.tsv"


@dataclass(frozen=True)
class Benchmark:
    name: str
    report_label: str
    scripts_dir: str
    checkout: str  # "" if none
    commit_file: str
    repo_key: str
    env_prefix: str
    repo_url: str
    phase: str
    run_one: bool

    @property
    def report_file(self) -> str:
        return f"{self.name}-results.json"

    @property
    def repo_web_url(self) -> str:
        """The repository's URL without ".git", as written in a manifest."""
        return re.sub(r"\.git$", "", self.repo_url).rstrip("/")


def load(scripts_root=None) -> list:
    """The benchmarks, in file order. scripts_root is the benchmark-scripts directory
    (default: the parent of this file's directory)."""
    root = Path(scripts_root) if scripts_root else Path(__file__).resolve().parents[1]
    path = root / FILE_NAME
    lines = [
        line
        for line in path.read_text().splitlines()
        if line.strip() and not line.startswith("#")
    ]
    rows = list(csv.DictReader(lines, delimiter="\t"))
    result = []
    for row in rows:
        values = {k: ("" if v == "-" else v) for k, v in row.items()}
        values["run_one"] = values["run_one"] == "yes"
        result.append(Benchmark(**values))
    return result
