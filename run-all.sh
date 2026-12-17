#!/bin/bash
# run-all.sh <HOL Light repo URL> <commit-ish> [benchmark-results dir]
#            [runs output dir path]
#
# Creates a fresh HOL Light workspace, runs holtest, s2n-bignum ARM and x86,
# Fermat, Flyspeck, Navier_Stokes, catalan-is-irrational, Horned_Sphere, Poincare,
# LightCake, parallel 4CT, and SquarePacking, writes all result JSON files to a dated
# directory under benchmark-results, and prepends the run to runs.json.
#
# If a benchmark's clone, dependency install, run, or collection fails, the
# failure is recorded and the remaining benchmarks still run. The run is then
# indexed with the reports that exist, the failures are listed in the
# manifest's notes, and the script exits nonzero.
#
# s2n-bignum, Flyspeck, Fermat, Navier_Stokes, catalan-is-irrational, Horned_Sphere,
# Poincare, LightCake, and SquarePacking default to the latest commit (HEAD) of their
# default branches. Set S2N_BIGNUM_COMMIT, FLYSPECK_COMMIT, FERMAT_COMMIT,
# NAVIER_STOKES_COMMIT, CATALAN_IS_IRRATIONAL_COMMIT, HORNED_SPHERE_COMMIT,
# POINCARE_COMMIT,
# LIGHTCAKE_COMMIT, or SQUARE_PACKING_COMMIT to pin a specific commit-ish
# instead.
#
# Set NOTIFY_TO to an e-mail address to be notified. Each benchmark's run.sh
# sends its own message when it ends, and run-all.sh sends a final summary, or
# a failure message if it stops early. Both list the steps that failed. See
# common/notify.sh for the settings.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/common/notify.sh"
# NOTIFY_LOG, if set by the caller, is this script's own output log. Keep it
# out of the environment so that child scripts do not inherit it.
run_all_log=${NOTIFY_LOG:-}
unset NOTIFY_LOG

if [ "$#" -lt 2 ] || [ "$#" -gt 4 ]; then
  echo "run-all.sh <HOL Light repo URL> <commit-ish> [benchmark-results dir]" >&2
  echo "           [runs output dir path]" >&2
  exit 1
fi

hol_repo_url=$1
hol_commit_ish=$2
results_root=${3:-"$HOME/benchmark-results"}
runs_parent=${4:-"$HOME/holbench-runs"}

s2n_repo_url=${S2N_BIGNUM_REPO_URL:-https://github.com/awslabs/s2n-bignum.git}
s2n_commit=${S2N_BIGNUM_COMMIT:-HEAD}
flyspeck_repo_url=${FLYSPECK_REPO_URL:-https://github.com/hol-light-family/Flyspeck.git}
flyspeck_commit=${FLYSPECK_COMMIT:-HEAD}
fermat_repo_url=${FERMAT_REPO_URL:-https://github.com/hol-light-family/Fermat.git}
fermat_commit=${FERMAT_COMMIT:-HEAD}
navier_stokes_repo_url=${NAVIER_STOKES_REPO_URL:-https://github.com/hol-light-family/Navier_Stokes.git}
navier_stokes_commit=${NAVIER_STOKES_COMMIT:-HEAD}
catalan_is_irrational_repo_url=${CATALAN_IS_IRRATIONAL_REPO_URL:-https://github.com/hol-light-family/catalan-is-irrational.git}
catalan_is_irrational_commit=${CATALAN_IS_IRRATIONAL_COMMIT:-HEAD}
horned_sphere_repo_url=${HORNED_SPHERE_REPO_URL:-https://github.com/hol-light-family/Horned_Sphere.git}
horned_sphere_commit=${HORNED_SPHERE_COMMIT:-HEAD}
poincare_repo_url=${POINCARE_REPO_URL:-https://github.com/hol-light-family/Poincare.git}
poincare_commit=${POINCARE_COMMIT:-HEAD}
lightcake_repo_url=${LIGHTCAKE_REPO_URL:-https://github.com/hol-light-family/LightCake.git}
lightcake_commit=${LIGHTCAKE_COMMIT:-HEAD}
square_packing_repo_url=${SQUARE_PACKING_REPO_URL:-https://github.com/hol-light-family/SquarePacking.git}
square_packing_commit=${SQUARE_PACKING_COMMIT:-HEAD}

mkdir -p "$results_root" "$runs_parent"
results_root=$(cd "$results_root" && pwd)
runs_parent=$(cd "$runs_parent" && pwd)

for command in git python3; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "$command is required but was not found on PATH" >&2
    exit 1
  fi
done

if "$script_dir/common/peak-memory.sh" --check; then
  echo "Memory usage measurement: enabled (systemd-run --user --scope)"
else
  echo "Memory usage measurement: disabled (systemd-run --user --scope is not available;" \
    "the results will have no memory figures)"
fi

scripts_commit=$(git -C "$script_dir" rev-parse HEAD)
if git -C "$script_dir" diff --quiet --ignore-submodules -- \
   && git -C "$script_dir" diff --cached --quiet --ignore-submodules -- \
   && [ -z "$(git -C "$script_dir" ls-files --others --exclude-standard)" ]; then
  scripts_dirty=false
else
  scripts_dirty=true
fi

# Failure bookkeeping, reported in the final e-mail and the run manifest.
overall_status=0
failures=()
current_step="Create HOL Light workspace"
finished=false
workspace=
result_dir=
result_summary=
create_log_tmp=

record_failure() {
  echo "FAILED: $1" >&2
  failures+=("$1")
  overall_status=1
}

# on_exit <status>: EXIT trap. Puts the failed steps, and the step that was
# running if the script stopped early, at the top of the notification.
on_exit() {
  local status=$1
  set +e
  [ -n "$create_log_tmp" ] && rm -f "$create_log_tmp"
  local text= failure
  if [ "$status" -ne 0 ] && [ "$finished" != true ]; then
    text+="run-all.sh stopped early during: $current_step"$'\n'
    echo "run-all.sh stopped early during: $current_step" >&2
  fi
  if [ "${#failures[@]}" -gt 0 ]; then
    text+="Failed steps:"$'\n'
    for failure in "${failures[@]}"; do
      text+="  - $failure"$'\n'
    done
  fi
  [ -n "$text" ] && text+=$'\n'
  [ -n "$result_dir" ] && text+="Results: $result_dir"$'\n'
  [ -n "$workspace" ] && text+="Logs: $workspace/logs"$'\n'
  [ -n "$result_summary" ] && text+=$'\n'"$result_summary"$'\n'
  NOTIFY_SUMMARY=$text
  notify_exit "$status"
}

start_date=$(date -u +%Y-%m-%d)
create_log_tmp=$(mktemp)
notify_on_exit "run-all.sh" "$run_all_log"
trap 'on_exit "$?"' EXIT

echo "===== Create HOL Light workspace ====="
echo "Repository: $hol_repo_url"
echo "Revision:   $hol_commit_ish"
if ! "$script_dir/init/ubuntu/create-workspace.sh" \
    "$runs_parent" "$hol_repo_url" "$hol_commit_ish" switch-5 \
    > "$create_log_tmp" 2>&1; then
  cat "$create_log_tmp" >&2
  exit 1
fi

workspace=$(sed -n 's/^Workspace ready: //p' "$create_log_tmp" | tail -1)
if [ -z "$workspace" ] || [ ! -d "$workspace/hol-light" ]; then
  echo "Could not determine the workspace created by create-workspace.sh" >&2
  cat "$create_log_tmp" >&2
  workspace=
  exit 1
fi

hol_dir="$workspace/hol-light"
hol_commit=$(cat "$hol_dir/HOL_LIGHT_COMMIT")
if [ ! -x "$hol_dir/_opam/bin/ocamlc" ]; then
  echo "The workspace OCaml compiler is missing: $hol_dir/_opam/bin/ocamlc" >&2
  exit 1
fi
ocaml_version=$("$hol_dir/_opam/bin/ocamlc" -version)
if ! [[ "$ocaml_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+([+~._-][A-Za-z0-9.+~-]+)?$ ]]; then
  echo "The workspace returned an invalid OCaml version: $ocaml_version" >&2
  exit 1
fi
hol_light_version=$(sed -n 's/^let hol_version = "\(.*\)";;$/\1/p' "$hol_dir/hol.ml" | head -n 1)
if [ -z "$hol_light_version" ]; then
  echo "Warning: could not read hol_version from $hol_dir/hol.ml" >&2
fi
run_id="$start_date-$hol_commit"

# Whether the HOL Light commit is on the default branch of its repository
# (true, false, or unknown if GitHub cannot be asked). The result pages leave
# out official runs of commits that are not on it, such as a feature branch.
# Set GITHUB_TOKEN to raise GitHub's API rate limit.
on_main_branch=$(python3 - "$hol_repo_url" "$hol_commit" <<'PY'
import json
import os
import re
import sys
import urllib.request

url, commit = sys.argv[1:3]
try:
    match = re.search(r"github\.com[:/]([^/]+/[^/]+?)(?:\.git)?/?$", url)
    if not match:
        raise ValueError(url)
    headers = {"Accept": "application/vnd.github+json"}
    if os.environ.get("GITHUB_TOKEN"):
        headers["Authorization"] = "Bearer " + os.environ["GITHUB_TOKEN"]

    def get(path):
        request = urllib.request.Request(
            f"https://api.github.com/repos/{match.group(1)}{path}", headers=headers)
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.load(response)

    default_branch = get("")["default_branch"]
    # "identical" or "behind": the commit is the branch tip or an ancestor.
    status = get(f"/compare/{default_branch}...{commit}")["status"]
    print("true" if status in ("identical", "behind") else "false")
except Exception as error:
    print(f"Could not tell whether {commit} is on the default branch: {error}",
          file=sys.stderr)
    print("unknown")
PY
)

if [ -e "$results_root/$run_id" ]; then
  echo "Result directory already exists: $results_root/$run_id" >&2
  echo "The fresh workspace was left at: $workspace" >&2
  exit 1
fi
result_dir="$results_root/$run_id"
mkdir -p "$workspace/logs" "$result_dir"
mv "$create_log_tmp" "$workspace/logs/create-workspace.log"
create_log_tmp=

echo "Workspace: $workspace"
echo "Results:   $result_dir"
echo "HOL Light: $hol_commit"
echo "OCaml:     $ocaml_version"
echo "Version:   ${hol_light_version:-unknown}"
echo "Scripts:   $scripts_commit (dirty=$scripts_dirty)"
echo "On main branch: $on_main_branch"

# setup_step <label> <log file> <command...>: run a clone or dependency step
# with its output in <log file>. On failure, record it, show the end of the
# log, and return nonzero so that the caller skips that benchmark.
setup_step() {
  local label=$1
  local log_file=$2
  shift 2
  current_step=$label
  if "$@" > "$log_file" 2>&1; then
    return 0
  else
    local status=$?
    record_failure "$label (exit $status)"
    echo "Log: $log_file" >&2
    tail -n 20 "$log_file" >&2
    return 1
  fi
}

run_and_record() {
  local label=$1
  local log_file=$2
  shift 2
  current_step=$label
  echo
  echo "===== $label ====="
  echo "Log: $log_file"
  if NOTIFY_LOG="$log_file" "$@" > "$log_file" 2>&1; then
    echo "Completed: $label"
  else
    local status=$?
    record_failure "$label (exit $status)"
  fi
}

collect_and_record() {
  local label=$1
  local stdout_file=$2
  shift 2
  current_step="$label collection"
  if "$@" > "$stdout_file"; then
    echo "Collected: $label"
  else
    local status=$?
    record_failure "$label collection (exit $status)"
  fi
}

# Fermat and Flyspeck are the longest benchmarks (about 4 hours each) and are
# single-core, so they are started first, in the background, and run alongside
# holtest and s2n-bignum. They are waited for with the other background
# benchmarks further down.
parallel_labels=()
parallel_pids=()
# start_parallel <label> <wrapper log> <command...>
start_parallel() {
  local label=$1 wrapper_log=$2
  shift 2
  "$@" > "$wrapper_log" 2>&1 &
  parallel_labels+=("$label")
  parallel_pids+=("$!")
}

# clone_benchmark <label> <log name> <script dir> <repo URL> <commit-ish>
#                 <checkout dir> <commit file>
clone_benchmark() {
  local label=$1 log_name=$2 dir=$3 url=$4 commit=$5 checkout=$6 commit_file=$7
  echo
  echo "===== Clone $label ====="
  if setup_step "$label clone" "$workspace/logs/$log_name-clone.log" \
      "$script_dir/$dir/ubuntu/clone-repo.sh" "$workspace" "$url" "$commit"; then
    echo "$label: $(cat "$workspace/$checkout/$commit_file")"
    return 0
  fi
  return 1
}

fermat_ready=false
clone_benchmark Fermat fermat Fermat \
  "$fermat_repo_url" "$fermat_commit" Fermat FERMAT_COMMIT \
  && fermat_ready=true
if $fermat_ready; then
  start_parallel Fermat "$workspace/logs/fermat-run-wrapper.log" \
    "$script_dir/fermat/ubuntu/run.sh" \
    "$workspace/Fermat" "$hol_dir" "$workspace/logs/fermat-run.log"
fi

flyspeck_ready=false
clone_benchmark Flyspeck flyspeck Flyspeck \
  "$flyspeck_repo_url" "$flyspeck_commit" Flyspeck FLYSPECK_COMMIT \
  && flyspeck_ready=true
if $flyspeck_ready; then
  start_parallel Flyspeck "$workspace/logs/flyspeck-run-wrapper.log" \
    "$script_dir/Flyspeck/ubuntu/run.sh" \
    "$workspace/Flyspeck" "$hol_dir" "$workspace/logs/flyspeck-run.log"
fi

# HOL Light holtest.
echo
echo "===== Prepare holtest dependencies ====="
if setup_step "HOL Light holtest dependencies" \
    "$workspace/logs/holtest-dependencies.log" \
    "$script_dir/hol-light/ubuntu/install-dependencies.sh" "$hol_dir"; then
  run_and_record \
    "HOL Light holtest" \
    "$workspace/logs/holtest-run.log" \
    "$script_dir/hol-light/ubuntu/run.sh" "$hol_dir" "$workspace/holtest-logs"
  collect_and_record \
    "HOL Light holtest" \
    "$workspace/logs/holtest-collect.stdout.json" \
    "$script_dir/hol-light/collect-results.py" \
    "$hol_dir" "$workspace/holtest-logs" \
    -o "$result_dir/hol-light-results.json"
fi

# s2n-bignum, pinned by default for comparison across HOL Light runs.
echo
echo "===== Clone s2n-bignum ====="
if setup_step "s2n-bignum clone" "$workspace/logs/s2n-clone.log" \
    "$script_dir/s2n-bignum/ubuntu/clone-repo.sh" \
    "$workspace" "$s2n_repo_url" "$s2n_commit" \
  && setup_step "s2n-bignum dependencies" "$workspace/logs/s2n-dependencies.log" \
    "$script_dir/s2n-bignum/ubuntu/install-dependencies.sh"; then
  echo "s2n-bignum: $(cat "$workspace/s2n-bignum/S2N_BIGNUM_COMMIT")"
  for arch in arm x86; do
    run_and_record \
      "s2n-bignum $arch" \
      "$workspace/logs/s2n-$arch-run.log" \
      "$script_dir/s2n-bignum/ubuntu/run.sh" \
      "$workspace/s2n-bignum" "$arch" "$hol_dir"
    collect_and_record \
      "s2n-bignum $arch" \
      "$workspace/logs/s2n-$arch-collect.stdout.json" \
      "$script_dir/s2n-bignum/collect-results.py" \
      "$workspace/s2n-bignum" "$arch" --hol-light-dir "$hol_dir" \
      -o "$result_dir/s2n-bignum-$arch-results.json"
  done
fi

# Navier_Stokes, catalan-is-irrational, Poincare, LightCake, and 4CT run
# together here, and Fermat and Flyspeck (started before holtest) are still
# running with them if they have not finished. They can safely overlap: Flyspeck's full
# sequence, Fermat's load, and the Navier_Stokes,
# catalan-is-irrational, Poincare, and LightCake sessions are single-core (Navier_Stokes
# peaks at about 8 GB, Poincare at about 18 GB), while 4CT uses OCaml domains
# and the run script enforces its own limit.
#
navier_stokes_ready=false
catalan_is_irrational_ready=false
horned_sphere_ready=false
poincare_ready=false
lightcake_ready=false
clone_benchmark Navier_Stokes navier-stokes navier-stokes \
  "$navier_stokes_repo_url" "$navier_stokes_commit" \
  Navier_Stokes NAVIER_STOKES_COMMIT \
  && navier_stokes_ready=true
clone_benchmark catalan-is-irrational catalan-is-irrational catalan-is-irrational \
  "$catalan_is_irrational_repo_url" "$catalan_is_irrational_commit" \
  catalan-is-irrational CATALAN_IS_IRRATIONAL_COMMIT \
  && catalan_is_irrational_ready=true
clone_benchmark Horned_Sphere horned-sphere horned-sphere \
  "$horned_sphere_repo_url" "$horned_sphere_commit" \
  Horned_Sphere HORNED_SPHERE_COMMIT \
  && horned_sphere_ready=true
clone_benchmark Poincare poincare poincare \
  "$poincare_repo_url" "$poincare_commit" Poincare POINCARE_COMMIT \
  && poincare_ready=true
clone_benchmark LightCake lightcake lightcake \
  "$lightcake_repo_url" "$lightcake_commit" LightCake LIGHTCAKE_COMMIT \
  && lightcake_ready=true

echo
echo "===== Start Navier_Stokes, catalan-is-irrational, Horned_Sphere, Poincare, LightCake, and parallel 4CT ====="
current_step="Navier_Stokes, catalan-is-irrational, Horned_Sphere, Poincare, LightCake, and 4CT (Fermat and Flyspeck still running in the background if started)"
if $navier_stokes_ready; then
  start_parallel Navier_Stokes "$workspace/logs/navier-stokes-run-wrapper.log" \
    "$script_dir/navier-stokes/ubuntu/run.sh" \
    "$workspace/Navier_Stokes" "$hol_dir" "$workspace/logs/navier-stokes-run.log"
fi
if $catalan_is_irrational_ready; then
  start_parallel catalan-is-irrational "$workspace/logs/catalan-is-irrational-run-wrapper.log" \
    "$script_dir/catalan-is-irrational/ubuntu/run.sh" \
    "$workspace/catalan-is-irrational" "$hol_dir" "$workspace/logs/catalan-is-irrational-run.log"
fi
if $horned_sphere_ready; then
  start_parallel Horned_Sphere "$workspace/logs/horned-sphere-run-wrapper.log" \
    "$script_dir/horned-sphere/ubuntu/run.sh" \
    "$workspace/Horned_Sphere" "$hol_dir" "$workspace/logs/horned-sphere-run.log"
fi
if $poincare_ready; then
  start_parallel Poincare "$workspace/logs/poincare-run-wrapper.log" \
    "$script_dir/poincare/ubuntu/run.sh" \
    "$workspace/Poincare" "$hol_dir" "$workspace/logs/poincare-run.log"
fi
if $lightcake_ready; then
  start_parallel LightCake "$workspace/logs/lightcake-run-wrapper.log" \
    "$script_dir/lightcake/ubuntu/run.sh" \
    "$workspace/LightCake" "$hol_dir" "$workspace/logs/lightcake-run.log"
fi
start_parallel 4CT "$workspace/logs/4ct-run-wrapper.log" \
  "$script_dir/4CT/ubuntu/run.sh" \
  "$hol_dir" "$workspace/logs/4ct-run.log"

for i in "${!parallel_pids[@]}"; do
  if wait "${parallel_pids[$i]}"; then
    echo "Completed: ${parallel_labels[$i]}"
  else
    status=$?
    record_failure "${parallel_labels[$i]} (exit $status)"
  fi
done

# Collect these now, so that a SquarePacking problem cannot lose them.
if $fermat_ready; then
  collect_and_record \
    "Fermat" \
    "$workspace/logs/fermat-collect.stdout.json" \
    "$script_dir/fermat/collect-results.py" \
    "$workspace/Fermat" "$workspace/logs/fermat-run.log" \
    --hol-light-dir "$hol_dir" -o "$result_dir/fermat-results.json"
fi
if $flyspeck_ready; then
  collect_and_record \
    "Flyspeck" \
    "$workspace/logs/flyspeck-collect.stdout.json" \
    "$script_dir/Flyspeck/collect-results.py" \
    "$workspace/Flyspeck" "$workspace/logs/flyspeck-run.log" \
    --hol-light-dir "$hol_dir" -o "$result_dir/flyspeck-results.json"
fi
if $navier_stokes_ready; then
  collect_and_record \
    "Navier_Stokes" \
    "$workspace/logs/navier-stokes-collect.stdout.json" \
    "$script_dir/navier-stokes/collect-results.py" \
    "$workspace/Navier_Stokes" "$workspace/logs/navier-stokes-run.log" \
    --hol-light-dir "$hol_dir" -o "$result_dir/navier-stokes-results.json"
fi
if $catalan_is_irrational_ready; then
  collect_and_record \
    "catalan-is-irrational" \
    "$workspace/logs/catalan-is-irrational-collect.stdout.json" \
    "$script_dir/catalan-is-irrational/collect-results.py" \
    "$workspace/catalan-is-irrational" "$workspace/logs/catalan-is-irrational-run.log" \
    --hol-light-dir "$hol_dir" -o "$result_dir/catalan-is-irrational-results.json"
fi
if $horned_sphere_ready; then
  collect_and_record \
    "Horned_Sphere" \
    "$workspace/logs/horned-sphere-collect.stdout.json" \
    "$script_dir/horned-sphere/collect-results.py" \
    "$workspace/Horned_Sphere" "$workspace/logs/horned-sphere-run.log" \
    --hol-light-dir "$hol_dir" -o "$result_dir/horned-sphere-results.json"
fi
if $poincare_ready; then
  collect_and_record \
    "Poincare" \
    "$workspace/logs/poincare-collect.stdout.json" \
    "$script_dir/poincare/collect-results.py" \
    "$workspace/Poincare" "$workspace/logs/poincare-run.log" \
    --hol-light-dir "$hol_dir" -o "$result_dir/poincare-results.json"
fi
if $lightcake_ready; then
  collect_and_record \
    "LightCake" \
    "$workspace/logs/lightcake-collect.stdout.json" \
    "$script_dir/lightcake/collect-results.py" \
    "$workspace/LightCake" "$workspace/logs/lightcake-run.log" \
    --hol-light-dir "$hol_dir" -o "$result_dir/lightcake-results.json"
fi
collect_and_record \
  "4CT" \
  "$workspace/logs/4ct-collect.stdout.json" \
  "$script_dir/4CT/collect-results.py" \
  "$hol_dir" "$workspace/logs/4ct-run.log" \
  -o "$result_dir/4ct-results.json"

# SquarePacking runs alone: its n10 and n12 builds use every core (OCaml
# domains, and processes for the n10 search), and n12 needs about 30 GB.
if clone_benchmark SquarePacking square-packing square-packing \
    "$square_packing_repo_url" "$square_packing_commit" \
    SquarePacking SQUARE_PACKING_COMMIT \
  && setup_step "SquarePacking dependencies" \
    "$workspace/logs/square-packing-dependencies.log" \
    "$script_dir/square-packing/ubuntu/install-dependencies.sh" "$workspace/SquarePacking"; then
  run_and_record \
    "SquarePacking" \
    "$workspace/logs/square-packing-run-wrapper.log" \
    "$script_dir/square-packing/ubuntu/run.sh" \
    "$workspace/SquarePacking" "$hol_dir" "$workspace/logs/square-packing-run.log"
  collect_and_record \
    "SquarePacking" \
    "$workspace/logs/square-packing-collect.stdout.json" \
    "$script_dir/square-packing/collect-results.py" \
    "$workspace/SquarePacking" "$workspace/logs/square-packing-run.log" \
    --hol-light-dir "$hol_dir" -o "$result_dir/square-packing-results.json"
fi

# Index the run with the reports that exist. Missing reports and failed steps
# are listed in the manifest's notes.
current_step="Index the run"
export RUN_ALL_RESULT_DIR="$result_dir"
export RUN_ALL_RESULTS_ROOT="$results_root"
export RUN_ALL_RUN_ID="$run_id"
export RUN_ALL_DATE="$start_date"
export RUN_ALL_HOL_COMMIT="$hol_commit"
export RUN_ALL_OCAML_VERSION="$ocaml_version"
export RUN_ALL_HOL_VERSION="$hol_light_version"
export RUN_ALL_HOL_REPO="$hol_repo_url"
export RUN_ALL_ON_MAIN_BRANCH="$on_main_branch"
export RUN_ALL_SCRIPTS_COMMIT="$scripts_commit"
export RUN_ALL_SCRIPTS_DIRTY="$scripts_dirty"
RUN_ALL_FAILURES=$(printf '%s\n' "${failures[@]}")
export RUN_ALL_FAILURES

if ! python3 <<'PY'
import json
import os
import re
from pathlib import Path

result_dir = Path(os.environ["RUN_ALL_RESULT_DIR"])
results_root = Path(os.environ["RUN_ALL_RESULTS_ROOT"])
run_id = os.environ["RUN_ALL_RUN_ID"]
report_entries = [
    ("HOL Light", "hol-light-results.json"),
    ("s2n-bignum ARM", "s2n-bignum-arm-results.json"),
    ("s2n-bignum x86", "s2n-bignum-x86-results.json"),
    ("Flyspeck", "flyspeck-results.json"),
    ("Fermat's Last Theorem (Fermat)", "fermat-results.json"),
    ("Navier-Stokes", "navier-stokes-results.json"),
    ("Catalan's constant irrational", "catalan-is-irrational-results.json"),
    ("Alexander's horned sphere (Horned_Sphere)", "horned-sphere-results.json"),
    ("Poincare conjecture", "poincare-results.json"),
    ("CakeML compiler correctness (LightCake)", "lightcake-results.json"),
    ("Four Colour Theorem", "4ct-results.json"),
    ("Square packing s(n) (SquarePacking)", "square-packing-results.json"),
]
present = [(label, name) for label, name in report_entries if (result_dir / name).is_file()]
missing = [label for label, name in report_entries if not (result_dir / name).is_file()]
if not present:
    raise SystemExit("Cannot index the run; no report files were written")
failures = [line for line in os.environ.get("RUN_ALL_FAILURES", "").splitlines() if line]
notes = []
if missing:
    notes.append("Partial run. No report for: " + ", ".join(missing) + ".")
if failures:
    notes.append("Failed steps: " + "; ".join(failures) + ".")

def github_web_url(url: str) -> str:
    url = re.sub(r"^git@github\.com:", "https://github.com/", url)
    return url.removesuffix(".git").rstrip("/")

hol_repository = github_web_url(os.environ["RUN_ALL_HOL_REPO"])
match = re.search(r"github\.com/([^/]+)/", hol_repository)
owner = match.group(1) if match else "custom"
hol_label = "HOL Light" if owner == "jrh13" else f"HOL Light ({owner})"

on_main = os.environ.get("RUN_ALL_ON_MAIN_BRANCH")
# Only a known answer is recorded. The history page leaves out runs marked
# false; a run without the field is shown.
main_field = {"on_main_branch": on_main == "true"} if on_main in ("true", "false") else {}

manifest = {
    "id": run_id,
    "date": os.environ["RUN_ALL_DATE"],
    "hol_light_label": hol_label,
    "hol_light_commit": os.environ["RUN_ALL_HOL_COMMIT"],
    **main_field,
    "ocaml_version": os.environ["RUN_ALL_OCAML_VERSION"],
    **({"hol_light_version": os.environ["RUN_ALL_HOL_VERSION"]}
       if os.environ.get("RUN_ALL_HOL_VERSION") else {}),
    "benchmark_scripts_commit": os.environ["RUN_ALL_SCRIPTS_COMMIT"],
    "benchmark_scripts_dirty": os.environ["RUN_ALL_SCRIPTS_DIRTY"] == "true",
    "repositories": {
        "HOL Light": hol_repository,
        "s2n-bignum": "https://github.com/awslabs/s2n-bignum",
        "Flyspeck": "https://github.com/hol-light-family/Flyspeck",
        "Fermat": "https://github.com/hol-light-family/Fermat",
        "Navier-Stokes": "https://github.com/hol-light-family/Navier_Stokes",
        "catalan-is-irrational": "https://github.com/hol-light-family/catalan-is-irrational",
        "Horned_Sphere": "https://github.com/hol-light-family/Horned_Sphere",
        "Poincare": "https://github.com/hol-light-family/Poincare",
        "LightCake": "https://github.com/hol-light-family/LightCake",
        "SquarePacking": "https://github.com/hol-light-family/SquarePacking",
        "benchmark-scripts": "https://github.com/hol-light-family/benchmark-scripts",
    },
    "reports": [{"label": label, "file": name} for label, name in present],
    **({"notes": notes} if notes else {}),
}
(result_dir / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")

index_path = results_root / "runs.json"
index = json.loads(index_path.read_text()) if index_path.is_file() else {"runs": []}
entry = {
    "id": run_id,
    "date": manifest["date"],
    "hol_light_label": hol_label,
    "hol_light_commit": manifest["hol_light_commit"],
    **main_field,
    "ocaml_version": manifest["ocaml_version"],
    "benchmark_scripts_commit": manifest["benchmark_scripts_commit"],
    "manifest": f"{run_id}/manifest.json",
}
index["runs"] = [entry] + [run for run in index.get("runs", []) if run.get("id") != run_id]
index_path.write_text(json.dumps(index, indent=2) + "\n")
PY
then
  record_failure "Indexing the run"
fi

echo
echo "===== Result summary ====="
current_step="Result summary"
result_summary=$(python3 - "$result_dir" <<'PY'
import json
import sys
from pathlib import Path

result_dir = Path(sys.argv[1])
for path in sorted(result_dir.glob("*-results.json")):
    try:
        data = json.loads(path.read_text())
        print(f"{path.name}: {data['counts']}")
    except (OSError, ValueError, KeyError) as e:
        print(f"{path.name}: unreadable ({e})")
PY
) || true
printf '%s\n' "$result_summary"

echo
echo "Workspace: $workspace"
echo "Results:   $result_dir"
if [ "$overall_status" -ne 0 ]; then
  echo "One or more steps failed:" >&2
  printf '  - %s\n' "${failures[@]}" >&2
fi
finished=true
exit "$overall_status"
