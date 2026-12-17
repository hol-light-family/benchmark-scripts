#!/bin/bash
# add-benchmark.sh <benchmark> <run id> [benchmark-results dir] [runs output dir path]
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
# <benchmark> is one of: fermat, flyspeck, navier-stokes, catalan-is-irrational,
# horned-sphere, poincare, lightcake. The other benchmarks (holtest,
# s2n-bignum, 4CT, SquarePacking) are not supported here.
#
# The script refuses to replace a report that already exists. Set
# <NAME>_COMMIT and <NAME>_REPO_URL (for example FERMAT_COMMIT) to pin a
# benchmark's revision or repository, as for run-all.sh.
#
# If the benchmark's run fails but its report was written, the report is still
# added (as failed), as run-all.sh does, and the script exits nonzero.
#
# Set NOTIFY_TO to an e-mail address to be notified; see common/notify.sh.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/common/notify.sh"
add_log=${NOTIFY_LOG:-}
unset NOTIFY_LOG

if [ "$#" -lt 2 ] || [ "$#" -gt 4 ]; then
  echo "add-benchmark.sh <benchmark> <run id> [benchmark-results dir]" >&2
  echo "                 [runs output dir path]" >&2
  echo "benchmarks: fermat flyspeck navier-stokes catalan-is-irrational" >&2
  echo "            horned-sphere poincare lightcake" >&2
  exit 1
fi

benchmark=$(printf '%s' "$1" | tr 'A-Z_' 'a-z-')
run_id=$2
results_root=${3:-"$HOME/benchmark-results"}
runs_parent=${4:-"$HOME/holbench-runs"}

# Per benchmark: label (as in run-all.sh's report list), report file, the
# directory of its scripts, its checkout directory, the name of its commit
# marker file, the key in manifest.repositories, and the default repository.
case "$benchmark" in
  fermat)
    label="Fermat's Last Theorem (Fermat)"; report=fermat-results.json
    scripts=fermat; checkout=Fermat; marker=FERMAT_COMMIT; repo_key=Fermat
    var=FERMAT; repo_url=https://github.com/hol-light-family/Fermat.git ;;
  flyspeck)
    label="Flyspeck"; report=flyspeck-results.json
    scripts=Flyspeck; checkout=Flyspeck; marker=FLYSPECK_COMMIT; repo_key=Flyspeck
    var=FLYSPECK; repo_url=https://github.com/hol-light-family/Flyspeck.git ;;
  navier-stokes)
    label="Navier-Stokes"; report=navier-stokes-results.json
    scripts=navier-stokes; checkout=Navier_Stokes; marker=NAVIER_STOKES_COMMIT
    repo_key=Navier-Stokes; var=NAVIER_STOKES
    repo_url=https://github.com/hol-light-family/Navier_Stokes.git ;;
  catalan-is-irrational)
    label="Catalan's constant irrational"; report=catalan-is-irrational-results.json
    scripts=catalan-is-irrational; checkout=catalan-is-irrational
    marker=CATALAN_IS_IRRATIONAL_COMMIT; repo_key=catalan-is-irrational
    var=CATALAN_IS_IRRATIONAL
    repo_url=https://github.com/hol-light-family/catalan-is-irrational.git ;;
  horned-sphere)
    label="Alexander's horned sphere (Horned_Sphere)"; report=horned-sphere-results.json
    scripts=horned-sphere; checkout=Horned_Sphere; marker=HORNED_SPHERE_COMMIT
    repo_key=Horned_Sphere; var=HORNED_SPHERE
    repo_url=https://github.com/hol-light-family/Horned_Sphere.git ;;
  poincare)
    label="Poincare conjecture"; report=poincare-results.json
    scripts=poincare; checkout=Poincare; marker=POINCARE_COMMIT
    repo_key=Poincare; var=POINCARE
    repo_url=https://github.com/hol-light-family/Poincare.git ;;
  lightcake)
    label="CakeML compiler correctness (LightCake)"; report=lightcake-results.json
    scripts=lightcake; checkout=LightCake; marker=LIGHTCAKE_COMMIT
    repo_key=LightCake; var=LIGHTCAKE
    repo_url=https://github.com/hol-light-family/LightCake.git ;;
  *)
    echo "Unsupported benchmark: $1" >&2
    echo "Supported: fermat flyspeck navier-stokes catalan-is-irrational horned-sphere poincare lightcake" >&2
    exit 1 ;;
esac
repo_url_var=${var}_REPO_URL
commit_var=${var}_COMMIT
repo_url=${!repo_url_var:-$repo_url}
bench_commit=${!commit_var:-HEAD}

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
if [ -e "$result_dir/$report" ]; then
  echo "$result_dir/$report already exists; not replacing it." >&2
  exit 1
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
    text+="add-benchmark.sh stopped early"$'\n'
  fi
  text+="Benchmark: $benchmark"$'\n'"Run: $run_id"$'\n'
  [ -n "$workspace" ] && text+="Logs: $workspace/logs"$'\n'
  [ -f "$result_dir/$report" ] && text+="Report: $result_dir/$report"$'\n'
  NOTIFY_SUMMARY=$text
  notify_exit "$status"
}
notify_on_exit "add-benchmark.sh $benchmark $run_id" "$add_log"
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
echo
echo "===== $label ====="
echo "Log: $run_log"
if NOTIFY_LOG="$run_log" "$script_dir/$scripts/ubuntu/run.sh" \
    "$workspace/$checkout" "$hol_dir" "$run_log" > "$run_log" 2>&1; then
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
    "$scripts_commit" "$benchmark" <<'PY'
import json
import re
import sys

path, label, report, repo_key, repo_url, scripts_commit, benchmark = sys.argv[1:8]
manifest = json.load(open(path))

reports = [r for r in manifest["reports"] if r["file"] != report]
reports.append({"label": label, "file": report})
manifest["reports"] = reports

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
