# Horned_Sphere benchmark scripts

Scripts for loading and checking the complete
[Horned_Sphere](https://github.com/hol-light-family/Horned_Sphere)
HOL Light formalization of Alexander's horned sphere.

In command descriptions, `<argument>` is required and `[argument]` is
optional. Replace the argument name with a value; do not type the brackets.

## Scripts

| Script | Purpose |
| --- | --- |
| `ubuntu/clone-repo.sh <workspace dir> [repo URL] [commit-ish]` | Clones Horned_Sphere into `<workspace dir>/Horned_Sphere`. Defaults to `https://github.com/hol-light-family/Horned_Sphere.git` at its latest default-branch commit (`HEAD`) and records the resolved commit in `HORNED_SPHERE_COMMIT`. |
| `ubuntu/run.sh <Horned_Sphere dir> <hol-light dir> [log file]` | Loads `check.ml` in one HOL Light session started in the repository root, then checks the theorems it reports and the axiom count. The default log is `<workspace dir>/horned-sphere-run.log`. |
| `collect-results.py <Horned_Sphere dir> [log file] [--hol-light-dir DIR] [-o out.json] [--no-write]` | Emits a one-test JSON report with timing, the checked theorem names, the axiom count, the Horned_Sphere/HOL Light commits, and shared machine metadata. Defaults to `<workspace dir>/horned-sphere-results.json`. |

## Typical flow

```bash
WS=~/holbench-runs/holbench-...

# Clone the latest default-branch commit. Pass URL and commit-ish to pin it.
horned-sphere/ubuntu/clone-repo.sh "$WS"

# Load the development and check its main theorems.
horned-sphere/ubuntu/run.sh "$WS/Horned_Sphere" "$WS/hol-light" \
  "$WS/logs/horned-sphere-run.log"
horned-sphere/collect-results.py "$WS/Horned_Sphere" \
  "$WS/logs/horned-sphere-run.log"
```

`run.sh` pipes `loadt "check.ml";;` into `hol.sh` with `LINE_EDITOR=env`, as
the Horned_Sphere README documents (ledit would echo the input into the log).
`check.ml` loads `make.ml`, which loads HOL Light's
`Multivariate/moretop.ml` and then the five files of `src/`.

The load is bracketed by `HORNED_STAGE_START check.ml <unix time>` and
`HORNED_STAGE_END ...` lines. These are printed by a child `date` process
because `Unix` is not loaded in the HOL Light toplevel.

## Success criteria

| Test | What it loads | Pass requires |
| --- | --- | --- |
| `Horned_Sphere/check.ml` | HOL Light `Multivariate/moretop.ml`, then all of `src/` through `make.ml` | `THEOREM_5_12`, `THEOREM_2_6`, `THEOREM_3_10`, `THEOREM_3_11`, `THEOREM_3_12`, `THEOREM_4_3` and `THEOREM_5_11` each reported with `hypotheses 0` and `conclusion as stated in check.ml: true`; `AXIOMS_COUNT 3`; `HORNED_SPHERE_CHECK_DONE` |

The expected statements are written in the repository's own `check.ml`, which
compares each theorem's conclusion with `aconv`. The headline `THEOREM_5_12`
says that the set `horned` is the sphere of the example system, is
homeomorphic to the unit sphere of R^3, has a non-simply-connected unbounded
complement, and is not the image of the unit sphere under any homeomorphism of
R^3. These scripts check that `check.ml` reports `true` for all seven
theorems; they do not restate the statements.

The test also fails if the log after the START marker contains a failure
marker (the same rule as `../common/check-failures.sh`) or if the session ends
before the END marker. A test with no START marker is `missing`. The OCaml
toplevel keeps going after a failed `loadt`, so these checks, not the HOL Light
exit status, decide the result. `run.sh` applies the same checks and exits
nonzero if any fails.

The repository also has `audit/check.ml` (an audit of the statement in the
notions of HOL Light's library) and `holtrace/` (re-checking with HOLTrace).
Neither is part of this benchmark.

## Resources

Upstream reports about 26 minutes of CPU time on one core with HOL Light
`7356947b`, of which about 20 minutes go to HOL Light's `Multivariate` library
and about 5 minutes to the development, with a peak of about 3.7 GiB.
`run-all.sh` runs this benchmark next to Flyspeck, Navier_Stokes,
catalan-is-irrational, Poincare, LightCake, and parallel 4CT because it is
single-core.

## HOL Light version

The Horned_Sphere README names the HOL Light commits it was checked with
(`924faf0c` and `7356947b`, both with OCaml 4.14.1). Other HOL Light checkouts
may also work; the full run is the compatibility check.
