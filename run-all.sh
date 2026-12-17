#!/bin/bash
# run-all.sh <HOL Light repo URL> <commit-ish> [benchmark-results dir]
#            [runs output dir path]
#
# Creates a fresh HOL Light workspace, runs every benchmark listed in
# benchmarks.tsv (holtest, s2n-bignum ARM and x86, Fermat, Flyspeck,
# Navier_Stokes, catalan-is-irrational, Horned_Sphere, Poincare, LightCake,
# parallel 4CT, and SquarePacking), writes all result JSON files to a dated
# directory under benchmark-results, and prepends the run to runs.json.
#
# If a benchmark's clone, dependency install, run, or collection fails, the
# failure is recorded and the remaining benchmarks still run. The run is then
# indexed with the reports that exist, the failures are listed in the
# manifest's notes, and the script exits nonzero.
#
# Every benchmark with a repository defaults to the latest commit (HEAD) of its
# default branch. Set <PREFIX>_COMMIT (for example FERMAT_COMMIT or
# S2N_BIGNUM_COMMIT) to pin a specific commit-ish instead, or <PREFIX>_REPO_URL
# to use another repository. The prefixes are in the env_prefix column of
# benchmarks.tsv.
#
# Set NOTIFY_TO to an e-mail address to be notified. Each benchmark's run.sh
# sends its own message when it ends, and run-all.sh sends a final summary, or
# a failure message if it stops early. Both list the steps that failed. See
# common/notify.sh for the settings.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/common/notify.sh"
source "$script_dir/common/benchmarks.sh"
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

s2n_repo_url=$(bm_repo_url s2n-bignum-arm)
s2n_commit=$(bm_commit s2n-bignum-arm)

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

# Fermat and Flyspeck (the "early" benchmarks of benchmarks.tsv) are the
# longest benchmarks (about 4 hours each) and are single-core, so they are
# started first, in the background, and run alongside holtest and s2n-bignum.
# They are waited for with the other background benchmarks further down.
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

# clone_benchmark <name>: clone a benchmark of benchmarks.tsv into the
# workspace. Returns nonzero if that failed.
clone_benchmark() {
  local name=$1 label checkout
  label=$(bm_get "$name" checkout)
  checkout=$label
  echo
  echo "===== Clone $label ====="
  if setup_step "$label clone" "$workspace/logs/$name-clone.log" \
      "$script_dir/$(bm_get "$name" scripts_dir)/ubuntu/clone-repo.sh" \
      "$workspace" "$(bm_repo_url "$name")" "$(bm_commit "$name")"; then
    echo "$label: $(cat "$workspace/$checkout/$(bm_get "$name" commit_file)")"
    return 0
  fi
  return 1
}

# start_benchmark <name>: start a cloned benchmark in the background.
start_benchmark() {
  local name=$1 checkout
  checkout=$(bm_get "$name" checkout)
  start_parallel "$checkout" "$workspace/logs/$name-run-wrapper.log" \
    "$script_dir/$(bm_get "$name" scripts_dir)/ubuntu/run.sh" \
    "$workspace/$checkout" "$hol_dir" "$workspace/logs/$name-run.log"
}

# collect_benchmark <name>: write the benchmark's report.
collect_benchmark() {
  local name=$1 checkout
  checkout=$(bm_get "$name" checkout)
  collect_and_record \
    "$checkout" \
    "$workspace/logs/$name-collect.stdout.json" \
    "$script_dir/$(bm_get "$name" scripts_dir)/collect-results.py" \
    "$workspace/$checkout" "$workspace/logs/$name-run.log" \
    --hol-light-dir "$hol_dir" -o "$result_dir/$(bm_report_file "$name")"
}

# ready[<name>] is true for a benchmark that was cloned.
declare -A ready
for name in $(bm_names early); do
  if clone_benchmark "$name"; then
    ready[$name]=true
    start_benchmark "$name"
  fi
done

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

# The "parallel" benchmarks (Navier_Stokes, catalan-is-irrational,
# Horned_Sphere, Poincare, LightCake, and 4CT) run together here, and the early
# ones (started before holtest) are still running with them if they have not
# finished. They can safely overlap: the Flyspeck and Fermat loads and the
# Navier_Stokes, catalan-is-irrational, Horned_Sphere, Poincare, and LightCake
# sessions are single-core (Navier_Stokes peaks at about 8 GB, Poincare at
# about 18 GB), while 4CT uses OCaml domains and the run script enforces its
# own limit.
parallel_names=()
for name in $(bm_names parallel); do
  if bm_has_repo "$name"; then
    parallel_names+=("$(bm_get "$name" checkout)")
    if clone_benchmark "$name"; then
      ready[$name]=true
    fi
  fi
done

echo
echo "===== Start ${parallel_names[*]}, and parallel 4CT ====="
current_step="${parallel_names[*]}, and 4CT (the early benchmarks still running in the background if started)"
for name in $(bm_names parallel); do
  if bm_has_repo "$name" && [ "${ready[$name]:-}" = true ]; then
    start_benchmark "$name"
  fi
done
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
for name in $(bm_names early) $(bm_names parallel); do
  if bm_has_repo "$name" && [ "${ready[$name]:-}" = true ]; then
    collect_benchmark "$name"
  fi
done
collect_and_record \
  "4CT" \
  "$workspace/logs/4ct-collect.stdout.json" \
  "$script_dir/4CT/collect-results.py" \
  "$hol_dir" "$workspace/logs/4ct-run.log" \
  -o "$result_dir/4ct-results.json"

# SquarePacking runs alone: its n10 and n12 builds use every core (OCaml
# domains, and processes for the n10 search), and n12 needs about 30 GB.
square_packing_checkout=$(bm_get square-packing checkout)
if clone_benchmark square-packing \
  && setup_step "SquarePacking dependencies" \
    "$workspace/logs/square-packing-dependencies.log" \
    "$script_dir/square-packing/ubuntu/install-dependencies.sh" \
    "$workspace/$square_packing_checkout"; then
  run_and_record \
    "SquarePacking" \
    "$workspace/logs/square-packing-run-wrapper.log" \
    "$script_dir/square-packing/ubuntu/run.sh" \
    "$workspace/$square_packing_checkout" "$hol_dir" "$workspace/logs/square-packing-run.log"
  collect_benchmark square-packing
fi

# Index the run with the reports that exist. Missing reports and failed steps
# are listed in the manifest's notes.
current_step="Index the run"
export RUN_ALL_SCRIPT_DIR="$script_dir"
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
import sys
from pathlib import Path

result_dir = Path(os.environ["RUN_ALL_RESULT_DIR"])
results_root = Path(os.environ["RUN_ALL_RESULTS_ROOT"])
run_id = os.environ["RUN_ALL_RUN_ID"]
sys.path.insert(0, os.path.join(os.environ["RUN_ALL_SCRIPT_DIR"], "common"))
import benchmarks  # noqa: E402

all_benchmarks = benchmarks.load(os.environ["RUN_ALL_SCRIPT_DIR"])
report_entries = [(b.report_label, b.report_file) for b in all_benchmarks]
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
        **{b.repo_key: b.repo_web_url for b in all_benchmarks if b.repo_url},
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
