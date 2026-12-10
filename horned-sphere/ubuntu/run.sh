#!/bin/bash
# run.sh <Horned_Sphere dir> <hol-light dir> [log file]
#
# Loads the complete Horned_Sphere development and prints its main results in
# one HOL Light session, started in the repository root as its README
# requires:
#
#   loadt "check.ml";;
#
# check.ml loads make.ml, then prints, for each main theorem, its number of
# hypotheses and whether its conclusion is exactly the statement written out
# in check.ml, and finally the number of axioms and HORNED_SPHERE_CHECK_DONE.
# The load is bracketed by HORNED_STAGE_START/END markers carrying the Unix
# time, which collect-results.py uses for timing.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "run.sh <Horned_Sphere dir> <hol-light dir> [log file]" >&2
  exit 1
fi

horned_root=$(cd "$1" && pwd)
hol_light_dir=$(cd "$2" && pwd)
log_file=${3:-"$(dirname "$horned_root")/horned-sphere-run.log"}
source "$script_dir/../../common/notify.sh"
notify_on_exit "Horned_Sphere" "$log_file"

for required in make.ml check.ml src/s5-example.ml; do
  if [ ! -f "$horned_root/$required" ]; then
    echo "$horned_root does not contain $required" >&2
    exit 1
  fi
done
if [ ! -x "$hol_light_dir/hol.sh" ]; then
  echo "$hol_light_dir/hol.sh is missing or not executable" >&2
  exit 1
fi

# Use the local opam switch with which this HOL Light checkout was built.
eval "$(opam env --switch "$hol_light_dir" --set-switch 2>/dev/null || opam env)"

# Run the toplevel directly, as the Horned_Sphere README documents. ledit
# would echo the piped commands into the log.
export LINE_EDITOR=env

mkdir -p "$(dirname "$log_file")"
log_file=$(cd "$(dirname "$log_file")" && pwd)/$(basename "$log_file")
command_file=$(mktemp)
init_file=$(mktemp)
trap 'status=$?; rm -f "$command_file" "$init_file"; notify_exit "$status"' EXIT

# Stage markers are printed by a child `date` process because Unix is not
# loaded in the HOL Light toplevel. Marker words are concatenated so the
# literal marker text never appears in the input.
#
# hol.sh installs the colored term/theorem printers, which wrap every token in
# ANSI escape codes; switch to the plain printers so the log is readable and
# can be searched for failure messages.
cat > "$command_file" <<'EOF'
set_color_printer false;;
let horned_bench_stage edge =
  print_newline (); flush stdout; flush stderr;
  ignore (Sys.command
    ("echo \"HORNED_" ^ "STAGE_" ^ edge ^ " check.ml $(date +%s)\""));;
horned_bench_stage "START";;
loadt "check.ml";;
horned_bench_stage "END";;
EOF

# hol.sh loads $HOL_ML_PATH at startup instead of hol.ml. It loads hol.ml and
# then the commands above with #use, so that results are printed as they are
# for input typed at the toplevel. Reading the commands from stdin instead
# uses more memory. stdin is /dev/null, so the toplevel exits when they end.
if ! grep -q HOL_ML_PATH "$hol_light_dir/hol.sh"; then
  echo "$hol_light_dir/hol.sh does not support HOL_ML_PATH" >&2
  exit 1
fi
printf '#use "hol.ml";;\n#use "%s";;\n' "$command_file" > "$init_file"

start_unixtime=$(date +%s)
{
  echo "Horned_Sphere root: $horned_root"
  echo "HOL Light directory: $hol_light_dir"
  echo "OCaml version: $(ocamlfind ocamlc -version 2>/dev/null || echo unknown)"
  echo "Start unixtime: $start_unixtime"
  echo
} > "$log_file"

set +e
(
  cd "$horned_root"
  HOL_ML_PATH="$init_file" \
    "$script_dir/../../common/peak-memory.sh" "$hol_light_dir/hol.sh" < /dev/null
) >> "$log_file" 2>&1
hol_status=$?
set -e

end_unixtime=$(date +%s)
elapsed=$((end_unixtime - start_unixtime))
{
  echo
  echo "Running time: $elapsed sec, Start unixtime: $start_unixtime, End unixtime: $end_unixtime"
  echo "HOL Light exit status: $hol_status"
} >> "$log_file"

if [ "$hol_status" -ne 0 ]; then
  echo "HOL Light exited with status $hol_status; see $log_file" >&2
  exit "$hol_status"
fi

# The toplevel continues after a failed loadt, so completion is judged from
# the reports printed by check.ml, not from the exit status.
for name in THEOREM_5_12 THEOREM_2_6 THEOREM_3_10 THEOREM_3_11 THEOREM_3_12 \
            THEOREM_4_3 THEOREM_5_11; do
  if ! grep -Eq "^(# )*$name +hypotheses 0  conclusion as stated in check\.ml: true\$" "$log_file"; then
    echo "$name was not proved with no hypotheses and the expected conclusion; see $log_file" >&2
    exit 1
  fi
done
if ! grep -Eq '^(# )*AXIOMS_COUNT 3$' "$log_file"; then
  echo "Expected AXIOMS_COUNT 3; see $log_file" >&2
  exit 1
fi
if ! grep -Eq '^(# )*HORNED_SPHERE_CHECK_DONE$' "$log_file"; then
  echo "HORNED_SPHERE_CHECK_DONE was not printed; see $log_file" >&2
  exit 1
fi

"$script_dir/../../common/check-failures.sh" "$log_file"
echo "Horned_Sphere development completed successfully."
echo "Log: $log_file"
