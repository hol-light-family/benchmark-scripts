# Fermat benchmark scripts

Scripts for loading and checking the complete
[Fermat](https://github.com/hol-light-family/Fermat) HOL Light formalization
of Fermat's Last Theorem (`FERMAT_LAST_THEOREM`).

In command descriptions, `<argument>` is required and `[argument]` is
optional. Replace the argument name with a value; do not type the brackets.

## Scripts

| Script | Purpose |
| --- | --- |
| `ubuntu/clone-repo.sh <workspace dir> [repo URL] [commit-ish]` | Clones Fermat into `<workspace dir>/Fermat`. Defaults to `https://github.com/hol-light-family/Fermat.git` at its latest default-branch commit (`HEAD`) and records the resolved commit in `FERMAT_COMMIT`. |
| `ubuntu/run.sh <Fermat dir> <hol-light dir> [log file]` | Loads `make.ml` in one HOL Light session started in the repository root, then checks `FERMAT_LAST_THEOREM` and the axiom count. The default log is `<workspace dir>/fermat-run.log`. |
| `collect-results.py <Fermat dir> [log file] [--hol-light-dir DIR] [-o out.json] [--no-write]` | Emits a one-test JSON report with timing, the checked theorem name, the axiom count, the Fermat/HOL Light commits, and shared machine metadata. Defaults to `<workspace dir>/fermat-results.json`. |

## Typical flow

```bash
WS=~/holbench-runs/holbench-...

# Clone the latest default-branch commit. Pass URL and commit-ish to pin it.
fermat/ubuntu/clone-repo.sh "$WS"

# Load the development and check the theorem.
fermat/ubuntu/run.sh "$WS/Fermat" "$WS/hol-light" "$WS/logs/fermat-run.log"
fermat/collect-results.py "$WS/Fermat" "$WS/logs/fermat-run.log"
```

`run.sh` starts HOL Light through `hol.sh` with `HOL_ML_PATH` set to a small
init file, as the Fermat README recommends for a batch load. The init file
loads `hol.ml` and then, in the same way as Fermat's own `init.ml`, runs
`loadt "make.ml";;`. Loading this way needs about 7 GB at its peak, against
about 30 GB when `make.ml` is typed at a running toplevel.

The load is bracketed by `FERMAT_STAGE_START make.ml <unix time>` and
`FERMAT_STAGE_END ...` lines. These are printed by a child `date` process
because `Unix` is not loaded in the HOL Light toplevel. After the load, the
session prints `FERMAT_THEOREM FERMAT_LAST_THEOREM hypotheses <n> conclusion
<bool>` and a `FERMAT_AXIOMS_COUNT <n>` line.

## Success criteria

| Test | What it loads | Pass requires |
| --- | --- | --- |
| `fermat/make.ml` | `FLT/fermat_last_theorem.ml`, and with it the 2,834 files of Fermat and the 180 library files of HOL Light that the proof reads | `FERMAT_LAST_THEOREM` with no hypotheses and exactly the expected conclusion; `FERMAT_AXIOMS_COUNT 3` |

The expected conclusion is written in `run.sh`, independently of the
development, and compared with `aconv`:

```
!n x y z:num. 3 <= n /\ ~(x = 0) /\ ~(y = 0) /\ ~(z = 0)
              ==> ~(x EXP n + y EXP n = z EXP n)
```

It uses only HOL Light's own notions, so the check does not trust the
development's definitions.

The test also fails if the log after the START marker contains a failure
marker (the same rule as `../common/check-failures.sh`) or if the session ends
before the END marker. A test with no START marker is `missing`. The OCaml
toplevel keeps going after a failed `loadt`, so these checks, not the HOL Light
exit status, decide the result. `run.sh` applies the same checks and exits
nonzero if any fails.

The load prints several hundred thousand progress lines from the development's
provers. They are not failures.

## Resources

Upstream reports about four hours on one core and 7 GB of memory (OCaml 5.4.0,
bytecode). `run-all.sh` starts this benchmark first, in the background, as it
does Flyspeck, so that it overlaps with the benchmarks that run before
SquarePacking, which runs alone at the end.

## HOL Light version

Fermat needs HOL Light at commit `18bf2086` or later.
