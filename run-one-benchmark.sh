#!/bin/bash
# run-one-benchmark.sh <benchmark> <run id> [benchmark-results dir] [runs output dir path]
#
# Runs ONE benchmark for an existing run under benchmark-results and adds its
# report to that run, without repeating the rest of run-all.sh. This is for a
# benchmark that was added after the run was made (for example Fermat), or one
# that failed in the run.
#
# <run id> is the name of the run's directory, <date>-<HOL Light commit>, for
# example 2026-12-13-18bf208633d206f69a63d7691630ed5ade0626fb. The HOL Light
# repository and commit are read from its manifest.json, a fresh workspace is
# built for that commit, the benchmark is cloned (latest commit of its default
# branch, as in run-all.sh), run, and collected into
# <results>/<run id>/<benchmark>-results.json, and the run's manifest.json is
# updated: the report is added, the benchmark's repository is recorded, and the
# benchmark is removed from the "No report for" note. runs.json needs no change.
#
# <benchmark> is a name in benchmarks.tsv whose run_one field is yes (fermat,
# flyspeck, navier-stokes, catalan-is-irrational, horned-sphere, poincare,
# lightcake). The other benchmarks are not supported here.
#
# The script refuses to replace a report that passed, and replaces one that did
# not (a benchmark that failed in the run). Set
# <PREFIX>_COMMIT and <PREFIX>_REPO_URL (for example FERMAT_COMMIT) to pin a
# benchmark's revision or repository, as for run-all.sh.
#
# If the benchmark's run fails but its report was written, the report is still
# added (as failed), as run-all.sh does, and the script exits nonzero. The
# benchmark's "Failed steps" in the manifest's notes are dropped once its
# report is added.
#
# Set NOTIFY_TO to an e-mail address to be notified; see common/notify.sh.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/common/notify.sh"
source "$script_dir/common/benchmarks.sh"
add_log=${NOTIFY_LOG:-}
unset NOTIFY_LOG

if [ "$#" -lt 2 ] || [ "$#" -gt 4 ]; then
  echo "run-one-benchmark.sh <benchmark> <run id> [benchmark-results dir]" >&2
  echo "                 [runs output dir path]" >&2
  echo "benchmarks: see benchmarks.tsv (run_one = yes)" >&2
  exit 1
fi

benchmark=$(printf '%s' "$1" | tr 'A-Z_' 'a-z-')
run_id=$2
results_root=${3:-"$HOME/benchmark-results"}
runs_parent=${4:-"$HOME/holbench-runs"}

# The benchmark's fields come from benchmarks.tsv.
if ! bm_exists "$benchmark" || [ "$(bm_get "$benchmark" run_one)" != yes ]; then
  echo "Unsupported benchmark: $1" >&2
  echo "Supported: $(for n in $(bm_names); do [ "$(bm_get "$n" run_one)" = yes ] && printf '%s ' "$n"; done)" >&2
  exit 1
fi
label=$(bm_get "$benchmark" report_label)
report=$(bm_report_file "$benchmark")
scripts=$(bm_get "$benchmark" scripts_dir)
checkout=$(bm_get "$benchmark" checkout)
marker=$(bm_get "$benchmark" commit_file)
repo_key=$(bm_get "$benchmark" repo_key)
repo_url=$(bm_repo_url "$benchmark")
bench_commit=$(bm_commit "$benchmark")

# The run id becomes a path and a git pathspec; accept only the run-all.sh form.
if ! [[ "$run_id" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9a-f]{40}$ ]]; then
  echo "Not a run id (<date>-<40-digit HOL Light commit>): $run_id" >&2
  exit 1
fi
for command in git python3; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "$command is required but was not found on PATH" >&2
    exit 1
  fi
done

results_root=$(cd "$results_root" && pwd)
result_dir="$results_root/$run_id"
manifest="$result_dir/manifest.json"
if [ ! -f "$manifest" ]; then
  echo "No manifest for run $run_id: $manifest" >&2
  exit 1
fi
# A passing report is never replaced. A failed or incomplete one is, so that a
# benchmark that failed in the run can be repeated.
if [ -e "$result_dir/$report" ]; then
  if python3 - "$result_dir/$report" <<'PY'
import json
import sys

counts = json.load(open(sys.argv[1])).get("counts", {})
sys.exit(0 if counts.get("fail", 1) == 0 and counts.get("missing", 1) == 0 else 1)
PY
  then
    echo "$result_dir/$report already has a passing result; not replacing it." >&2
    exit 1
  fi
  echo "Replacing the existing $report, which did not pass."
fi
mkdir -p "$runs_parent"
runs_parent=$(cd "$runs_parent" && pwd)

# HOL Light repository, commit and OCaml version of the original run.
read -r hol_repo hol_commit run_ocaml < <(python3 - "$manifest" <<'PY'
import json
import sys

m = json.load(open(sys.argv[1]))
print(m["repositories"]["HOL Light"], m["hol_light_commit"], m["ocaml_version"])
PY
)
if [ "${run_id:11}" != "$hol_commit" ]; then
  echo "Run id $run_id does not match the manifest's HOL Light commit $hol_commit" >&2
  exit 1
fi

scripts_commit=$(git -C "$script_dir" rev-parse HEAD)
overall_status=0
workspace=
finished=false

on_exit() {
  local status=$1
  set +e
  local text=
  if [ "$status" -ne 0 ] && [ "$finished" != true ]; then
    text+="run-one-benchmark.sh stopped early"$'\n'
  fi
  text+="Benchmark: $benchmark"$'\n'"Run: $run_id"$'\n'
  [ -n "$workspace" ] && text+="Logs: $workspace/logs"$'\n'
  [ -f "$result_dir/$report" ] && text+="Report: $result_dir/$report"$'\n'
  NOTIFY_SUMMARY=$text
  notify_exit "$status"
}
notify_on_exit "run-one-benchmark.sh $benchmark $run_id" "$add_log"
trap 'on_exit "$?"' EXIT

echo "===== Create HOL Light workspace ====="
echo "Repository: $hol_repo"
echo "Revision:   $hol_commit"
create_log=$(mktemp)
if ! "$script_dir/init/ubuntu/create-workspace.sh" \
    "$runs_parent" "$hol_repo" "$hol_commit" switch-5 > "$create_log" 2>&1; then
  cat "$create_log" >&2
  rm -f "$create_log"
  exit 1
fi
workspace=$(sed -n 's/^Workspace ready: //p' "$create_log" | tail -1)
if [ -z "$workspace" ] || [ ! -d "$workspace/hol-light" ]; then
  echo "Could not determine the workspace created by create-workspace.sh" >&2
  cat "$create_log" >&2
  rm -f "$create_log"
  workspace=
  exit 1
fi
mkdir -p "$workspace/logs"
mv "$create_log" "$workspace/logs/create-workspace.log"
hol_dir="$workspace/hol-light"

built_commit=$(cat "$hol_dir/HOL_LIGHT_COMMIT")
if [ "$built_commit" != "$hol_commit" ]; then
  echo "The workspace has HOL Light $built_commit, not $hol_commit" >&2
  exit 1
fi
ocaml_version=$("$hol_dir/_opam/bin/ocamlc" -version)
echo "Workspace: $workspace"
echo "HOL Light: $built_commit"
echo "OCaml:     $ocaml_version (run: $run_ocaml)"
if [ "$ocaml_version" != "$run_ocaml" ]; then
  echo "Warning: the OCaml version differs from the original run's" >&2
fi

echo
echo "===== Clone $label ====="
clone_log="$workspace/logs/$scripts-clone.log"
if ! "$script_dir/$scripts/ubuntu/clone-repo.sh" \
    "$workspace" "$repo_url" "$bench_commit" > "$clone_log" 2>&1; then
  tail -n 20 "$clone_log" >&2
  echo "FAILED: $label clone" >&2
  exit 1
fi
echo "$label: $(cat "$workspace/$checkout/$marker")"

run_log="$workspace/logs/$scripts-run.log"
wrapper_log="$workspace/logs/$scripts-run-wrapper.log"
echo
echo "===== $label ====="
echo "Log: $run_log"
# run.sh writes $run_log itself; its own messages go to a separate file.
if NOTIFY_LOG="$run_log" "$script_dir/$scripts/ubuntu/run.sh" \
    "$workspace/$checkout" "$hol_dir" "$run_log" > "$wrapper_log" 2>&1; then
  echo "Completed: $label"
else
  status=$?
  echo "FAILED: $label (exit $status)" >&2
  overall_status=1
fi

if "$script_dir/$scripts/collect-results.py" \
    "$workspace/$checkout" "$run_log" --hol-light-dir "$hol_dir" \
    -o "$result_dir/$report" > "$workspace/logs/$scripts-collect.stdout.json"; then
  echo "Collected: $label"
else
  status=$?
  echo "FAILED: $label collection (exit $status)" >&2
  overall_status=1
fi
if [ ! -f "$result_dir/$report" ]; then
  echo "No report was written for $label" >&2
  exit 1
fi

echo
echo "===== Add $report to $manifest ====="
python3 - "$manifest" "$label" "$report" "$repo_key" "$repo_url" \
    "$scripts_commit" "$benchmark" "$checkout" <<'PY'
import json
import re
import sys

path, label, report, repo_key, repo_url, scripts_commit, benchmark, checkout = sys.argv[1:9]
manifest = json.load(open(path))

# Keep the order of benchmarks.tsv: put the report where the benchmark's
# label stood, or after the others if it is new.
old = manifest["reports"]
entry = {"label": label, "file": report}
if any(r["file"] == report for r in old):
    manifest["reports"] = [entry if r["file"] == report else r for r in old]
else:
    manifest["reports"] = old + [entry]

web_url = re.sub(r"\.git$", "", re.sub(r"^git@github\.com:", "https://github.com/", repo_url)).rstrip("/")
manifest["repositories"][repo_key] = web_url

# Drop the benchmark from the "Partial run. No report for: ..." note.
notes = []
for note in manifest.get("notes", []):
    m = re.fullmatch(r"Partial run\. No report for: (.*)\.", note)
    if m:
        missing = [x for x in m.group(1).split(", ") if x != label]
        if missing:
            notes.append("Partial run. No report for: " + ", ".join(missing) + ".")
    elif note.startswith("Failed steps: "):
        # run-all.sh lists "<checkout> (exit N)", "<checkout> clone (exit N)" and
        # "<checkout> collection (exit N)"; the ones of this benchmark are repaired.
        steps = [x for x in note[len("Failed steps: "):].rstrip(".").split("; ")
                 if not re.fullmatch(re.escape(checkout) + r"( clone| collection)? \(exit \d+\)", x)]
        if steps:
            notes.append("Failed steps: " + "; ".join(steps) + ".")
    else:
        notes.append(note)
if notes:
    manifest["notes"] = notes
else:
    manifest.pop("notes", None)

# Provenance: this report was added after the run, by these scripts.
manifest.setdefault("added_reports", []).append(
    {"file": report, "benchmark": benchmark, "benchmark_scripts_commit": scripts_commit}
)
with open(path, "w") as f:
    json.dump(manifest, f, indent=2)
    f.write("\n")
PY

echo
echo "Workspace: $workspace"
echo "Report:    $result_dir/$report"
finished=true
exit "$overall_status"
