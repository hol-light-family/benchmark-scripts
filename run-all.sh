#!/bin/bash
# run-all.sh <HOL Light repo URL> <commit-ish> [benchmark-results dir]
#            [runs output dir path]
#
# Creates a fresh HOL Light workspace, runs holtest, s2n-bignum ARM and x86,
# Flyspeck, Navier_Stokes, catalan-is-irrational, Poincare, LightCake,
# parallel 4CT, and SquarePacking, writes all result JSON files to a dated
# directory under benchmark-results, and prepends the run to runs.json.
#
# s2n-bignum, Flyspeck, Navier_Stokes, catalan-is-irrational, Poincare,
# LightCake, and SquarePacking default to the latest commit (HEAD) of their
# default branches. Set S2N_BIGNUM_COMMIT, FLYSPECK_COMMIT,
# NAVIER_STOKES_COMMIT, CATALAN_IS_IRRATIONAL_COMMIT, POINCARE_COMMIT,
# LIGHTCAKE_COMMIT, or SQUARE_PACKING_COMMIT to pin a specific commit-ish
# instead.
#
# Set NOTIFY_TO to an e-mail address to be notified. Each benchmark's run.sh
# sends its own message when it ends, and run-all.sh sends a final summary, or
# a failure message if it stops early. See common/notify.sh for the settings.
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
navier_stokes_repo_url=${NAVIER_STOKES_REPO_URL:-https://github.com/hol-light-family/Navier_Stokes.git}
navier_stokes_commit=${NAVIER_STOKES_COMMIT:-HEAD}
catalan_is_irrational_repo_url=${CATALAN_IS_IRRATIONAL_REPO_URL:-https://github.com/hol-light-family/catalan-is-irrational.git}
catalan_is_irrational_commit=${CATALAN_IS_IRRATIONAL_COMMIT:-HEAD}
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

scripts_commit=$(git -C "$script_dir" rev-parse HEAD)
if git -C "$script_dir" diff --quiet --ignore-submodules -- \
   && git -C "$script_dir" diff --cached --quiet --ignore-submodules -- \
   && [ -z "$(git -C "$script_dir" ls-files --others --exclude-standard)" ]; then
  scripts_dirty=false
else
  scripts_dirty=true
fi

start_date=$(date -u +%Y-%m-%d)
create_log=$(mktemp)
notify_on_exit "run-all.sh" "$run_all_log"
trap 'status=$?; rm -f "$create_log"; notify_exit "$status"' EXIT

echo "===== Create HOL Light workspace ====="
echo "Repository: $hol_repo_url"
echo "Revision:   $hol_commit_ish"
if ! "$script_dir/init/ubuntu/create-workspace.sh" \
    "$runs_parent" "$hol_repo_url" "$hol_commit_ish" switch-5 \
    > "$create_log" 2>&1; then
  cat "$create_log" >&2
  exit 1
fi

workspace=$(sed -n 's/^Workspace ready: //p' "$create_log" | tail -1)
if [ -z "$workspace" ] || [ ! -d "$workspace/hol-light" ]; then
  echo "Could not determine the workspace created by create-workspace.sh" >&2
  cat "$create_log" >&2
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
result_dir="$results_root/$run_id"

if [ -e "$result_dir" ]; then
  echo "Result directory already exists: $result_dir" >&2
  echo "The fresh workspace was left at: $workspace" >&2
  exit 1
fi
mkdir -p "$workspace/logs" "$result_dir"
mv "$create_log" "$workspace/logs/create-workspace.log"
create_log="$workspace/logs/create-workspace.log"
trap 'notify_exit "$?"' EXIT

echo "Workspace: $workspace"
echo "Results:   $result_dir"
echo "HOL Light: $hol_commit"
echo "OCaml:     $ocaml_version"
echo "Version:   ${hol_light_version:-unknown}"
echo "Scripts:   $scripts_commit (dirty=$scripts_dirty)"

overall_status=0
record_failure() {
  echo "FAILED: $1" >&2
  overall_status=1
}

run_and_record() {
  local label=$1
  local log_file=$2
  shift 2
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
  if "$@" > "$stdout_file"; then
    echo "Collected: $label"
  else
    local status=$?
    record_failure "$label collection (exit $status)"
  fi
}

# HOL Light holtest.
echo
echo "===== Prepare holtest dependencies ====="
"$script_dir/hol-light/ubuntu/install-dependencies.sh" "$hol_dir" \
  > "$workspace/logs/holtest-dependencies.log" 2>&1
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

# s2n-bignum, pinned by default for comparison across HOL Light runs.
echo
echo "===== Clone s2n-bignum ====="
"$script_dir/s2n-bignum/ubuntu/clone-repo.sh" \
  "$workspace" "$s2n_repo_url" "$s2n_commit" \
  > "$workspace/logs/s2n-clone.log" 2>&1
echo "s2n-bignum: $(cat "$workspace/s2n-bignum/S2N_BIGNUM_COMMIT")"
"$script_dir/s2n-bignum/ubuntu/install-dependencies.sh" \
  > "$workspace/logs/s2n-dependencies.log" 2>&1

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

# Flyspeck, Navier_Stokes, catalan-is-irrational, Poincare, LightCake, and 4CT
# can safely overlap: Flyspeck's full sequence and the Navier_Stokes,
# catalan-is-irrational, Poincare, and LightCake sessions are single-core (Navier_Stokes
# peaks at about 8 GB, Poincare at about 18 GB), while 4CT uses OCaml domains
# and the run script enforces its own limit.
echo
echo "===== Clone Flyspeck ====="
"$script_dir/Flyspeck/ubuntu/clone-repo.sh" \
  "$workspace" "$flyspeck_repo_url" "$flyspeck_commit" \
  > "$workspace/logs/flyspeck-clone.log" 2>&1
echo "Flyspeck: $(cat "$workspace/Flyspeck/FLYSPECK_COMMIT")"

echo
echo "===== Clone Navier_Stokes ====="
"$script_dir/navier-stokes/ubuntu/clone-repo.sh" \
  "$workspace" "$navier_stokes_repo_url" "$navier_stokes_commit" \
  > "$workspace/logs/navier-stokes-clone.log" 2>&1
echo "Navier_Stokes: $(cat "$workspace/Navier_Stokes/NAVIER_STOKES_COMMIT")"

echo
echo "===== Clone catalan-is-irrational ====="
"$script_dir/catalan-is-irrational/ubuntu/clone-repo.sh" \
  "$workspace" "$catalan_is_irrational_repo_url" "$catalan_is_irrational_commit" \
  > "$workspace/logs/catalan-is-irrational-clone.log" 2>&1
echo "catalan-is-irrational: $(cat "$workspace/catalan-is-irrational/CATALAN_IS_IRRATIONAL_COMMIT")"

echo
echo "===== Clone Poincare ====="
"$script_dir/poincare/ubuntu/clone-repo.sh" \
  "$workspace" "$poincare_repo_url" "$poincare_commit" \
  > "$workspace/logs/poincare-clone.log" 2>&1
echo "Poincare: $(cat "$workspace/Poincare/POINCARE_COMMIT")"

echo
echo "===== Clone LightCake ====="
"$script_dir/lightcake/ubuntu/clone-repo.sh" \
  "$workspace" "$lightcake_repo_url" "$lightcake_commit" \
  > "$workspace/logs/lightcake-clone.log" 2>&1
echo "LightCake: $(cat "$workspace/LightCake/LIGHTCAKE_COMMIT")"

echo
echo "===== Start Flyspeck, Navier_Stokes, catalan-is-irrational, Poincare, LightCake, and parallel 4CT ====="
"$script_dir/Flyspeck/ubuntu/run.sh" \
  "$workspace/Flyspeck" "$hol_dir" "$workspace/logs/flyspeck-run.log" \
  > "$workspace/logs/flyspeck-run-wrapper.log" 2>&1 &
flyspeck_pid=$!

"$script_dir/navier-stokes/ubuntu/run.sh" \
  "$workspace/Navier_Stokes" "$hol_dir" "$workspace/logs/navier-stokes-run.log" \
  > "$workspace/logs/navier-stokes-run-wrapper.log" 2>&1 &
navier_stokes_pid=$!

"$script_dir/catalan-is-irrational/ubuntu/run.sh" \
  "$workspace/catalan-is-irrational" "$hol_dir" "$workspace/logs/catalan-is-irrational-run.log" \
  > "$workspace/logs/catalan-is-irrational-run-wrapper.log" 2>&1 &
catalan_is_irrational_pid=$!

"$script_dir/poincare/ubuntu/run.sh" \
  "$workspace/Poincare" "$hol_dir" "$workspace/logs/poincare-run.log" \
  > "$workspace/logs/poincare-run-wrapper.log" 2>&1 &
poincare_pid=$!

"$script_dir/lightcake/ubuntu/run.sh" \
  "$workspace/LightCake" "$hol_dir" "$workspace/logs/lightcake-run.log" \
  > "$workspace/logs/lightcake-run-wrapper.log" 2>&1 &
lightcake_pid=$!

"$script_dir/4CT/ubuntu/run.sh" \
  "$hol_dir" "$workspace/logs/4ct-run.log" \
  > "$workspace/logs/4ct-run-wrapper.log" 2>&1 &
fourct_pid=$!

if wait "$flyspeck_pid"; then
  echo "Completed: Flyspeck"
else
  status=$?
  record_failure "Flyspeck (exit $status)"
fi
if wait "$navier_stokes_pid"; then
  echo "Completed: Navier_Stokes"
else
  status=$?
  record_failure "Navier_Stokes (exit $status)"
fi
if wait "$catalan_is_irrational_pid"; then
  echo "Completed: catalan-is-irrational"
else
  status=$?
  record_failure "catalan-is-irrational (exit $status)"
fi
if wait "$poincare_pid"; then
  echo "Completed: Poincare"
else
  status=$?
  record_failure "Poincare (exit $status)"
fi
if wait "$lightcake_pid"; then
  echo "Completed: LightCake"
else
  status=$?
  record_failure "LightCake (exit $status)"
fi
if wait "$fourct_pid"; then
  echo "Completed: 4CT"
else
  status=$?
  record_failure "4CT (exit $status)"
fi

# SquarePacking runs alone: its n10 and n12 builds use every core (OCaml
# domains, and processes for the n10 search), and n12 needs about 30 GB.
echo
echo "===== Clone SquarePacking ====="
"$script_dir/square-packing/ubuntu/clone-repo.sh" \
  "$workspace" "$square_packing_repo_url" "$square_packing_commit" \
  > "$workspace/logs/square-packing-clone.log" 2>&1
echo "SquarePacking: $(cat "$workspace/SquarePacking/SQUARE_PACKING_COMMIT")"
"$script_dir/square-packing/ubuntu/install-dependencies.sh" "$workspace/SquarePacking" \
  > "$workspace/logs/square-packing-dependencies.log" 2>&1
run_and_record \
  "SquarePacking" \
  "$workspace/logs/square-packing-run-wrapper.log" \
  "$script_dir/square-packing/ubuntu/run.sh" \
  "$workspace/SquarePacking" "$hol_dir" "$workspace/logs/square-packing-run.log"

collect_and_record \
  "Flyspeck" \
  "$workspace/logs/flyspeck-collect.stdout.json" \
  "$script_dir/Flyspeck/collect-results.py" \
  "$workspace/Flyspeck" "$workspace/logs/flyspeck-run.log" \
  --hol-light-dir "$hol_dir" -o "$result_dir/flyspeck-results.json"
collect_and_record \
  "Navier_Stokes" \
  "$workspace/logs/navier-stokes-collect.stdout.json" \
  "$script_dir/navier-stokes/collect-results.py" \
  "$workspace/Navier_Stokes" "$workspace/logs/navier-stokes-run.log" \
  --hol-light-dir "$hol_dir" -o "$result_dir/navier-stokes-results.json"
collect_and_record \
  "catalan-is-irrational" \
  "$workspace/logs/catalan-is-irrational-collect.stdout.json" \
  "$script_dir/catalan-is-irrational/collect-results.py" \
  "$workspace/catalan-is-irrational" "$workspace/logs/catalan-is-irrational-run.log" \
  --hol-light-dir "$hol_dir" -o "$result_dir/catalan-is-irrational-results.json"
collect_and_record \
  "Poincare" \
  "$workspace/logs/poincare-collect.stdout.json" \
  "$script_dir/poincare/collect-results.py" \
  "$workspace/Poincare" "$workspace/logs/poincare-run.log" \
  --hol-light-dir "$hol_dir" -o "$result_dir/poincare-results.json"
collect_and_record \
  "LightCake" \
  "$workspace/logs/lightcake-collect.stdout.json" \
  "$script_dir/lightcake/collect-results.py" \
  "$workspace/LightCake" "$workspace/logs/lightcake-run.log" \
  --hol-light-dir "$hol_dir" -o "$result_dir/lightcake-results.json"
collect_and_record \
  "4CT" \
  "$workspace/logs/4ct-collect.stdout.json" \
  "$script_dir/4CT/collect-results.py" \
  "$hol_dir" "$workspace/logs/4ct-run.log" \
  -o "$result_dir/4ct-results.json"
collect_and_record \
  "SquarePacking" \
  "$workspace/logs/square-packing-collect.stdout.json" \
  "$script_dir/square-packing/collect-results.py" \
  "$workspace/SquarePacking" "$workspace/logs/square-packing-run.log" \
  --hol-light-dir "$hol_dir" -o "$result_dir/square-packing-results.json"

# Publish the run to the results index only if all ten report files exist.
export RUN_ALL_RESULT_DIR="$result_dir"
export RUN_ALL_RESULTS_ROOT="$results_root"
export RUN_ALL_RUN_ID="$run_id"
export RUN_ALL_DATE="$start_date"
export RUN_ALL_HOL_COMMIT="$hol_commit"
export RUN_ALL_OCAML_VERSION="$ocaml_version"
export RUN_ALL_HOL_VERSION="$hol_light_version"
export RUN_ALL_HOL_REPO="$hol_repo_url"
export RUN_ALL_SCRIPTS_COMMIT="$scripts_commit"
export RUN_ALL_SCRIPTS_DIRTY="$scripts_dirty"

python3 <<'PY'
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
    ("Navier-Stokes", "navier-stokes-results.json"),
    ("Catalan's constant irrational", "catalan-is-irrational-results.json"),
    ("Poincare conjecture", "poincare-results.json"),
    ("CakeML compiler correctness (LightCake)", "lightcake-results.json"),
    ("Four Colour Theorem", "4ct-results.json"),
    ("Square packing s(n) (SquarePacking)", "square-packing-results.json"),
]
missing = [name for _, name in report_entries if not (result_dir / name).is_file()]
if missing:
    raise SystemExit(f"Cannot index the run; missing reports: {', '.join(missing)}")

def github_web_url(url: str) -> str:
    url = re.sub(r"^git@github\.com:", "https://github.com/", url)
    return url.removesuffix(".git").rstrip("/")

hol_repository = github_web_url(os.environ["RUN_ALL_HOL_REPO"])
match = re.search(r"github\.com/([^/]+)/", hol_repository)
owner = match.group(1) if match else "custom"
hol_label = "HOL Light" if owner == "jrh13" else f"HOL Light ({owner})"

manifest = {
    "id": run_id,
    "date": os.environ["RUN_ALL_DATE"],
    "hol_light_label": hol_label,
    "hol_light_commit": os.environ["RUN_ALL_HOL_COMMIT"],
    "ocaml_version": os.environ["RUN_ALL_OCAML_VERSION"],
    **({"hol_light_version": os.environ["RUN_ALL_HOL_VERSION"]}
       if os.environ.get("RUN_ALL_HOL_VERSION") else {}),
    "benchmark_scripts_commit": os.environ["RUN_ALL_SCRIPTS_COMMIT"],
    "benchmark_scripts_dirty": os.environ["RUN_ALL_SCRIPTS_DIRTY"] == "true",
    "repositories": {
        "HOL Light": hol_repository,
        "s2n-bignum": "https://github.com/awslabs/s2n-bignum",
        "Flyspeck": "https://github.com/hol-light-family/Flyspeck",
        "Navier-Stokes": "https://github.com/hol-light-family/Navier_Stokes",
        "catalan-is-irrational": "https://github.com/hol-light-family/catalan-is-irrational",
        "Poincare": "https://github.com/hol-light-family/Poincare",
        "LightCake": "https://github.com/hol-light-family/LightCake",
        "SquarePacking": "https://github.com/hol-light-family/SquarePacking",
        "benchmark-scripts": "https://github.com/hol-light-family/benchmark-scripts",
    },
    "reports": [{"label": label, "file": name} for label, name in report_entries],
}
(result_dir / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")

index_path = results_root / "runs.json"
index = json.loads(index_path.read_text()) if index_path.is_file() else {"runs": []}
entry = {
    "id": run_id,
    "date": manifest["date"],
    "hol_light_label": hol_label,
    "hol_light_commit": manifest["hol_light_commit"],
    "ocaml_version": manifest["ocaml_version"],
    "benchmark_scripts_commit": manifest["benchmark_scripts_commit"],
    "manifest": f"{run_id}/manifest.json",
}
index["runs"] = [entry] + [run for run in index.get("runs", []) if run.get("id") != run_id]
index_path.write_text(json.dumps(index, indent=2) + "\n")
PY

echo
echo "===== Result summary ====="
summary_file=$(mktemp)
python3 - "$result_dir" <<'PY' | tee "$summary_file"
import json
import sys
from pathlib import Path

result_dir = Path(sys.argv[1])
for path in sorted(result_dir.glob("*-results.json")):
    data = json.loads(path.read_text())
    print(f"{path.name}: {data['counts']}")
PY

echo
echo "Workspace: $workspace"
echo "Results:   $result_dir"
NOTIFY_SUMMARY="Results: $result_dir
Workspace: $workspace
$(cat "$summary_file")"
rm -f "$summary_file"
if [ "$overall_status" -ne 0 ]; then
  echo "One or more benchmarks or collectors failed." >&2
fi
exit "$overall_status"
