# HOL benchmark scripts

Scripts for creating a fresh HOL Light workspace and running benchmark families.

Published reports and the browser dashboard live in the companion
[benchmark-results repository](https://github.com/hol-light-family/benchmark-results/).

In command descriptions, `<argument>` is required and `[argument]` is
optional. Replace the argument name with a value; do not type the brackets.

## Run the complete suite

`run-all.sh` creates a workspace, runs every benchmark, writes the twelve JSON
reports and a manifest under the requested results directory, and prepends the
run to `runs.json`:

```bash
./run-all.sh \
  <HOL Light repo URL> \
  <commit-ish> \
  [benchmark-results dir] \
  [runs parent output dir]
```

The last two arguments default to `~/benchmark-results` and
`~/holbench-runs`. For example:

```bash
./run-all.sh \
  https://github.com/jrh13/hol-light.git \
  <HOL Light commit>
```

s2n-bignum, Flyspeck, Fermat, Navier_Stokes, catalan-is-irrational, Horned_Sphere,
Poincare, LightCake, and SquarePacking default to the latest commit (`HEAD`) of their default branches. The resolved commits are printed and recorded in
the result files. To pin specific revisions instead:

```bash
S2N_BIGNUM_COMMIT=<commit-ish> \
FLYSPECK_COMMIT=<commit-ish> \
FERMAT_COMMIT=<commit-ish> \
NAVIER_STOKES_COMMIT=<commit-ish> \
CATALAN_IS_IRRATIONAL_COMMIT=<commit-ish> \
HORNED_SPHERE_COMMIT=<commit-ish> \
POINCARE_COMMIT=<commit-ish> \
LIGHTCAKE_COMMIT=<commit-ish> \
SQUARE_PACKING_COMMIT=<commit-ish> \
  ./run-all.sh <HOL Light repo URL> <commit-ish>
```

The script runs the major stages sequentially, except Fermat, Flyspeck,
Navier-Stokes, catalan-is-irrational, Horned_Sphere, Poincare, LightCake, and
parallel 4CT. Fermat and Flyspeck (about four hours each) start first, before
holtest. Those eight overlap because Fermat, Flyspeck, Navier-Stokes,
catalan-is-irrational, Horned_Sphere, Poincare, and LightCake are single-core. SquarePacking runs alone after them, because its builds use
every core. If a benchmark's clone, dependency install, run, or collection
fails, the script records the failure, skips that benchmark's later steps, and
continues with the others. It then indexes the run with the reports that exist,
lists the failed steps and missing reports in the manifest's `notes`, and exits
nonzero. The final e-mail lists the failed steps, and the step that was running
if the script stopped early.
It refuses to overwrite an existing result directory.

## Run one benchmark for an existing run

`run-one-benchmark.sh` runs a single benchmark for a run that is already under
`benchmark-results` and adds its report to that run's `manifest.json`. Use it
for a benchmark that was added after the run, or one that failed in it:

```bash
./run-one-benchmark.sh \
  <benchmark> \
  <run id> \
  [benchmark-results dir] \
  [runs parent output dir]
```

`<benchmark>` is a name from `benchmarks.tsv` whose `run_one` is `yes`:
`fermat`, `flyspeck`, `navier-stokes`, `catalan-is-irrational`,
`horned-sphere`, `poincare`, or `lightcake`.
`<run id>` is the run's directory name, for example
`2026-12-13-18bf208633d206f69a63d7691630ed5ade0626fb`. The script builds a
fresh HOL Light workspace at the run's commit (from the manifest), runs the
benchmark at the latest commit of its default branch (or its `<NAME>_COMMIT`
variable), writes `<run id>/<benchmark>-results.json`, and updates the
manifest: the report is listed, the benchmark's repository is recorded, the
benchmark leaves the "No report for" note, and an `added_reports` entry records
the benchmark-scripts commit. `runs.json` does not change. It refuses to
replace an existing report. The holscript poller runs it for a `holbench` mail
with the benchmark name and run id on lines 3 and 4.

## The list of benchmarks

`benchmarks.tsv` is the one list of benchmarks: names, report labels, script
directories, checkout directories, default repositories, the environment
variable prefix that pins a commit or repository (`<PREFIX>_COMMIT`,
`<PREFIX>_REPO_URL`), the phase of `run-all.sh` that runs the benchmark, and
whether `run-one-benchmark.sh` supports it. `run-all.sh`,
`run-one-benchmark.sh` and the holscript poller read it through
`common/benchmarks.sh` and `common/benchmarks.py`. To add a benchmark, add a
row, the benchmark's directory (`ubuntu/clone-repo.sh`, `ubuntu/run.sh`,
`collect-results.py`), and an entry in the results repository's
`benchmarks-registry.js`.

Most `collect-results.py` scripts are thin: they supply how to read their log
and call `run_collector` in `common/collect_common.py`, which does the
argument parsing, commit lookup, JSON layout, and exit status.

## E-mail notifications

Set `NOTIFY_TO` to receive an e-mail when each benchmark's `run.sh` ends,
whether it passed or failed, and when `run-all.sh` ends or stops early:

```bash
NOTIFY_TO=you@example.com ./run-all.sh <HOL Light repo URL> <commit-ish>
```

Each message has the exit status, host, elapsed time, and the last lines of
the log. `NOTIFY_TO` may list several addresses separated by commas. Nothing
is sent when `NOTIFY_TO` is unset. The scripts try `mail`,
`msmtp`, then `sendmail`, so configure one of them on the machine (for
example `~/.msmtprc`); no credentials are stored in this repository. If no
mailer works, the message is saved as `UNSENT-*.txt` in `$NOTIFY_UNSENT_DIR`
(default `/tmp`). `NOTIFY_FROM` sets the sender address. See
`common/notify.sh` for the other settings.

## Create a workspace

Start by creating and building a fresh HOL Light workspace:

```bash
mkdir -p ~/holbench-runs
./init/ubuntu/create-workspace.sh ~/holbench-runs
```

The command creates a timestamped directory such as:

```text
~/holbench-runs/holbench-YYYY-MM-DD-HH.MM.<unix-time>/
└── hol-light/
```

Its full syntax is:

```text
init/ubuntu/create-workspace.sh <parent dir> [repo URL] [commit-ish] [switch|switch-5]
```

Defaults:

- repository: `https://github.com/jrh13/hol-light`
- revision: `HEAD`, resolved to the latest default-branch commit
- opam target: `switch-5`

For a reproducible run, pass a commit explicitly:

```bash
./init/ubuntu/create-workspace.sh \
  ~/holbench-runs \
  https://github.com/jrh13/hol-light \
  <HOL Light commit> \
  switch-5
```

Set `WS` to the directory created by that command, then create a place for
command logs:

```bash
WS=~/holbench-runs/holbench-...
mkdir -p "$WS/logs"
```

The setup script checks required Ubuntu packages and reports an `apt-get`
command if any are missing. It expects `opam` to have already been initialized.

## Run individual benchmarks

Each benchmark directory has a README that explains how to run that benchmark
in the workspace and collect its JSON report:

| Benchmark | Instructions |
| --- | --- |
| HOL Light holtest | [`hol-light/README.md`](hol-light/README.md) |
| s2n-bignum (ARM and x86) | [`s2n-bignum/README.md`](s2n-bignum/README.md) |
| Flyspeck | [`Flyspeck/README.md`](Flyspeck/README.md) |
| Fermat's Last Theorem (Fermat) | [`fermat/README.md`](fermat/README.md) |
| Four Colour Theorem | [`4CT/README.md`](4CT/README.md) |
| Navier-Stokes | [`navier-stokes/README.md`](navier-stokes/README.md) |
| Catalan's constant is irrational | [`catalan-is-irrational/README.md`](catalan-is-irrational/README.md) |
| Alexander's horned sphere (Horned_Sphere) | [`horned-sphere/README.md`](horned-sphere/README.md) |
| Poincare conjecture | [`poincare/README.md`](poincare/README.md) |
| CakeML compiler correctness (LightCake) | [`lightcake/README.md`](lightcake/README.md) |
| Square packing s(n) (SquarePacking) | [`square-packing/README.md`](square-packing/README.md) |

## Result format

Collectors print JSON to standard output and also write their default report
file at the workspace root. Use `-o <path>` to choose another destination or
`--no-write` for standard output only.

Every report includes:

- pass/fail/skip/missing counts,
- per-test timing and log paths,
- the applicable HOL Light and project commit hashes, and
- shared machine metadata: architecture, CPU model, online cores, and memory, and
- `peak_memory_bytes`, `peak_memory_gib` and `peak_memory_method`: the peak
  memory of the benchmark run. The fields are absent when it was not measured.

Each `run.sh` runs its main command through `common/peak-memory.sh`. It uses
the cgroup v2 `memory.peak` of a transient `systemd-run --user --scope`, which
covers the whole process tree. There is no fallback: without cgroup v2 and a
systemd user session (for a cron job, set `XDG_RUNTIME_DIR` and
`DBUS_SESSION_BUS_ADDRESS`) the command runs unmeasured. `run-all.sh` says at
the start whether measurement is enabled, and `common/peak-memory.sh --check`
tests it. Set `PEAK_MEMORY_DISABLE=1` to skip measurement.

The run manifest also records the OCaml compiler version used by the workspace.

The collectors exit nonzero for failed or missing work. Keep raw logs until the
JSON has been collected and checked.
