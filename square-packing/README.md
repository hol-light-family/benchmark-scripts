# square-packing benchmark scripts

Scripts for building and checking the
[SquarePacking](https://github.com/hol-light-family/SquarePacking) HOL Light
formalizations of `s(n)`, the side of the smallest square containing `n`
non-overlapping unit squares, for the solved cases n = 5, 10 and 12.

In command descriptions, `<argument>` is required and `[argument]` is
optional. Replace the argument name with a value; do not type the brackets.

## Scripts

| Script | Purpose |
| --- | --- |
| `ubuntu/clone-repo.sh <workspace dir> [repo URL] [commit-ish]` | Clones SquarePacking into `<workspace dir>/SquarePacking`. Defaults to `https://github.com/hol-light-family/SquarePacking.git` at its latest default-branch commit (`HEAD`) and records the resolved commit in `SQUARE_PACKING_COMMIT`. |
| `ubuntu/install-dependencies.sh <SquarePacking dir>` | Creates `<SquarePacking dir>/.venv` with NumPy and SciPy for the untrusted Python oracles of n10 and n12 (skipped if it already works). `run.sh` calls it unless `SQ_PYTHON` is set. Needs `python3` with `venv` (Ubuntu: `python3-venv`). |
| `ubuntu/run.sh <SquarePacking dir> <hol-light dir> [log file]` | Builds the cases one after another, each in a fresh HOL Light session through the repository's `shared/build.sh`. The default log is `<workspace dir>/square-packing-run.log`; each case's session log is `<SquarePacking dir>/n<N>/make.log`. |
| `collect-results.py <SquarePacking dir> [log file] [--hol-light-dir DIR] [-o out.json] [--no-write]` | Emits a three-test JSON report (one test per case) with timing, the checked theorem names, the SquarePacking/HOL Light commits, and shared machine metadata. Defaults to `<workspace dir>/square-packing-results.json`. |

## Typical flow

```bash
WS=~/holbench-runs/holbench-...

# Clone the latest default-branch commit. Pass URL and commit-ish to pin it.
square-packing/ubuntu/clone-repo.sh "$WS"

# Build n5, n10 and n12 and check their statements.
square-packing/ubuntu/run.sh "$WS/SquarePacking" "$WS/hol-light" \
  "$WS/logs/square-packing-run.log"
square-packing/collect-results.py "$WS/SquarePacking" \
  "$WS/logs/square-packing-run.log"
```

Set `SQUARE_PACKING_CASES` (default `n5 n10 n12`) to build a subset.

## Success criteria

Each case is one test. The run log brackets each build with
`SQUARE_STAGE_START n<N> <unix time>` and
`SQUARE_STAGE_END n<N> <unix time> status <exit status>` lines. A test passes if:
- `shared/build.sh n<N>/make.ml` exited with status 0;
- its output, between the markers, has the line
  `n=<N> STATEMENT CHECKED: |- square_packing_side <N> = <value> (no hypotheses; axioms: INFINITY_AX, SELECT_AX, ETA_AX only)`
  with the expected value;
- its output has `BUILD OK: n<N>/make.log`.

| Test | Value |
| --- | --- |
| `SquarePacking/n5/make.ml` | `&2 + sqrt(&2) / &2` |
| `SquarePacking/n10/make.ml` | `&3 + sqrt(&2) / &2` |
| `SquarePacking/n12/make.ml` | `&4` |

The `STATEMENT CHECKED` line is printed by `n<N>/statement.ml` at the end of
the build. It is printed only after `statement.ml` has done three checks:
- `SQUARE_PACKING_SIDE_<N>` and `PACKS_<N>` have exactly the expected conclusions (`aconv`);
- they have no hypotheses;
- `check_axioms ()` passes.

`shared/build.sh` exits 0 only if that line is present and the session log
has no error line (`Error`, `Exception`, `FAILED`, `STAGEFAIL`). A test with no
START marker is `missing`. The generic `../common/check-failures.sh` scan is
not applied: the n12 log legitimately reports the exceptions of parallel proof
steps that were retried alone (`PARRETRY`), and `shared/build.sh` applies its
own stricter rule.

## Resources

On a 96-core arm64 machine (OCaml 5.5, HOL Light `bafe174`):

| Case | Wall time | Peak memory | Parallel |
| --- | --- | --- | --- |
| n5 | 6.5 min | 2 GB | no |
| n10 | 16 min | 7 GB | yes: OCaml domains, and processes for its search |
| n12 | 1.5 h | 27-31 GB | yes: OCaml domains |

The builds use all cores unless `SQ_DOMAINS` is set. For that reason
`run-all.sh` runs this benchmark on its own, after the overlapping
single-core group and 4CT have finished. The builds need OCaml 5: their
parallel steps use OCaml 5 domains.

## HOL Light version

Each case's `n<N>/README.md` names the HOL Light commit it was checked with
(currently `bafe174`, jrh13/hol-light master of 2026-12-02). n12 needs a HOL
Light that includes the changes of jrh13/hol-light PR #219. The full run is
the compatibility check.
