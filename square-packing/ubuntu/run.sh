#!/bin/bash
# run.sh <SquarePacking dir> <hol-light dir> [log file]
#
# Builds every case of SquarePacking (n5, n10, n12), each in a fresh HOL Light
# session through the repository's own build script:
#
#   HOLLIGHT_DIR=<hol-light dir> shared/build.sh n<N>/make.ml
#
# Each build is bracketed by SQUARE_STAGE_START/END markers carrying the Unix
# time and the build's exit status; collect-results.py uses them for timing.
# shared/build.sh writes the HOL Light session log to n<N>/make.log and exits 0
# only if that log has the line "n=<N> STATEMENT CHECKED" (printed by
# n<N>/statement.ml after it has compared both theorems with their expected
# statements, checked that they have no hypotheses, and run check_axioms) and
# no error line. Its summary lines are copied into the log given here.
#
# The cases are run one after another. n10 and n12 run proof steps on OCaml 5
# domains and the n10 search on processes: SQ_DOMAINS (default: all online
# cores) caps both. n12 needs about 30 GB of memory with 96 domains.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "run.sh <SquarePacking dir> <hol-light dir> [log file]" >&2
  exit 1
fi

sp_root=$(cd "$1" && pwd)
hol_light_dir=$(cd "$2" && pwd)
log_file=${3:-"$(dirname "$sp_root")/square-packing-run.log"}
source "$script_dir/../../common/notify.sh"
notify_on_exit "square-packing" "$log_file"

cases=${SQUARE_PACKING_CASES:-"n5 n10 n12"}
for case_dir in $cases; do
  if [ ! -f "$sp_root/$case_dir/make.ml" ]; then
    echo "$sp_root does not contain $case_dir/make.ml" >&2
    exit 1
  fi
done
if [ ! -x "$sp_root/shared/build.sh" ]; then
  echo "$sp_root/shared/build.sh is missing or not executable" >&2
  exit 1
fi
if [ ! -x "$hol_light_dir/hol.sh" ]; then
  echo "$hol_light_dir/hol.sh is missing or not executable" >&2
  exit 1
fi

# Use the local opam switch with which this HOL Light checkout was built.
eval "$(opam env --switch "$hol_light_dir" --set-switch 2>/dev/null || opam env)"

ocaml_major=$(ocamlfind ocamlc -version | cut -d. -f1)
if [ "$ocaml_major" -lt 5 ]; then
  echo "SquarePacking requires OCaml 5 or later; found $(ocamlfind ocamlc -version)." >&2
  exit 1
fi

# The Python oracles (n10, n12): $SQ_PYTHON, else <root>/.venv/bin/python.
if [ -z "${SQ_PYTHON:-}" ]; then
  "$script_dir/install-dependencies.sh" "$sp_root"
fi

mkdir -p "$(dirname "$log_file")"
log_file=$(cd "$(dirname "$log_file")" && pwd)/$(basename "$log_file")

start_unixtime=$(date +%s)
{
  echo "SquarePacking root: $sp_root"
  echo "HOL Light directory: $hol_light_dir"
  echo "OCaml version: $(ocamlfind ocamlc -version 2>/dev/null || echo unknown)"
  echo "Cases: $cases"
  echo "SQ_DOMAINS: ${SQ_DOMAINS:-unset (all cores)}"
  echo "Start unixtime: $start_unixtime"
  echo
} > "$log_file"

overall=0
for case_dir in $cases; do
  echo "SQUARE_STAGE_START $case_dir $(date +%s)" >> "$log_file"
  set +e
  (
    cd "$sp_root"
    HOLLIGHT_DIR="$hol_light_dir" \
      "$script_dir/../../common/peak-memory.sh" shared/build.sh "$case_dir/make.ml"
  ) >> "$log_file" 2>&1
  status=$?
  set -e
  echo "SQUARE_STAGE_END $case_dir $(date +%s) status $status" >> "$log_file"
  echo "Case log: $sp_root/$case_dir/make.log" >> "$log_file"
  if [ "$status" -ne 0 ]; then
    echo "$case_dir failed (exit $status); see $sp_root/$case_dir/make.log" >&2
    overall=1
  fi
done

end_unixtime=$(date +%s)
elapsed=$((end_unixtime - start_unixtime))
{
  echo
  echo "Running time: $elapsed sec, Start unixtime: $start_unixtime, End unixtime: $end_unixtime"
} >> "$log_file"

if [ "$overall" -ne 0 ]; then
  exit 1
fi
echo "SquarePacking builds completed successfully."
echo "Log: $log_file"
