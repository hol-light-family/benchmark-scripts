#!/bin/bash
# run.sh <Fermat dir> <hol-light dir> [log file]
#
# Loads the complete Fermat's Last Theorem development in one HOL Light
# session, started in the repository root as its README requires:
#
#   loadt "make.ml";;
#
# The load is bracketed by FERMAT_STAGE_START/END markers carrying the Unix
# time, which collect-results.py uses for timing. Afterwards the session
# reports whether FERMAT_LAST_THEOREM has no hypotheses and exactly the
# expected conclusion, and the number of axioms.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "run.sh <Fermat dir> <hol-light dir> [log file]" >&2
  exit 1
fi

fermat_root=$(cd "$1" && pwd)
hol_light_dir=$(cd "$2" && pwd)
log_file=${3:-"$(dirname "$fermat_root")/fermat-run.log"}
source "$script_dir/../../common/notify.sh"
notify_on_exit "fermat" "$log_file"

for required in make.ml FLT/fermat_last_theorem.ml check.ml; do
  if [ ! -f "$fermat_root/$required" ]; then
    echo "$fermat_root does not contain $required" >&2
    exit 1
  fi
done
if [ ! -x "$hol_light_dir/hol.sh" ]; then
  echo "$hol_light_dir/hol.sh is missing or not executable" >&2
  exit 1
fi

# Use the local opam switch with which this HOL Light checkout was built.
eval "$(opam env --switch "$hol_light_dir" --set-switch 2>/dev/null || opam env)"

# Run the toplevel directly, as the Fermat README documents.
# ledit would echo the piped commands into the log.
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
# The expected statement is written here, independently of the development,
# and uses only HOL Light's own notions (natural numbers and EXP), so
# checking the conclusion of FERMAT_LAST_THEOREM does not trust the
# development's definitions. It is compared with aconv. Each report is its own
# phrase, so a missing theorem only drops that report (and prints an Error:
# line).
#
# hol.sh installs the colored term/theorem printers, which wrap every token in
# ANSI escape codes; switch to the plain printers so the log is readable and
# can be searched for failure messages.
cat > "$command_file" <<'EOF'
set_color_printer false;;
let flt_bench_stage edge =
  print_newline (); flush stdout; flush stderr;
  ignore (Sys.command
    ("echo \"FERMAT_" ^ "STAGE_" ^ edge ^ " make.ml $(date +%s)\""));;
flt_bench_stage "START";;
loadt "make.ml";;
flt_bench_stage "END";;
let flt_bench_report name th expected =
  Printf.printf ("\nFERMAT_" ^^ "THEOREM %s hypotheses %d conclusion %b\n%!")
    name (List.length (hyp th)) (aconv (concl th) expected);;
flt_bench_report "FERMAT_LAST_THEOREM"
  FERMAT_LAST_THEOREM
  `!n x y z:num. 3 <= n /\ ~(x = 0) /\ ~(y = 0) /\ ~(z = 0)
                 ==> ~(x EXP n + y EXP n = z EXP n)`;;
Printf.printf ("\nFERMAT_" ^^ "AXIOMS_COUNT %d\n%!") (List.length (axioms ()));;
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
  echo "Fermat root: $fermat_root"
  echo "HOL Light directory: $hol_light_dir"
  echo "OCaml version: $(ocamlfind ocamlc -version 2>/dev/null || echo unknown)"
  echo "Start unixtime: $start_unixtime"
  echo
} > "$log_file"

set +e
(
  cd "$fermat_root"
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
# the reports printed after the load, not from the exit status.
if ! grep -Eq "^(# )*FERMAT_THEOREM FERMAT_LAST_THEOREM hypotheses 0 conclusion true\$" "$log_file"; then
  echo "FERMAT_LAST_THEOREM was not proved with no hypotheses and the expected conclusion; see $log_file" >&2
  exit 1
fi
if ! grep -Eq '^(# )*FERMAT_AXIOMS_COUNT 3$' "$log_file"; then
  echo "Expected FERMAT_AXIOMS_COUNT 3; see $log_file" >&2
  exit 1
fi

"$script_dir/../../common/check-failures.sh" "$log_file"
echo "Fermat development completed successfully."
echo "Log: $log_file"
