#!/bin/bash
# benchmarks.sh: read benchmarks.tsv, the list of benchmarks.
#
# Source this file; do not run it.
#
#   source "$script_dir/common/benchmarks.sh"
#   for name in $(bm_names early); do
#     echo "$(bm_get "$name" checkout) $(bm_repo_url "$name") $(bm_commit "$name")"
#   done
#
# Fields are those of benchmarks.tsv (see its header). "-" in the file reads
# as the empty string.
#
#   bm_names [phase]        names of the benchmarks, in file order; only those
#                           of the phase if one is given
#   bm_get <name> <field>   a field of a benchmark
#   bm_exists <name>        succeeds if the benchmark is listed
#   bm_repo_url <name>      <env_prefix>_REPO_URL if set, else the default
#   bm_commit <name>        <env_prefix>_COMMIT if set, else HEAD
#   bm_has_repo <name>      succeeds if the benchmark has a repository to clone
#   bm_report_file <name>   <name>-results.json

_bm_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
_bm_fields=(name report_label scripts_dir checkout commit_file repo_key env_prefix repo_url phase run_one)
declare -A _BM
_BM_NAMES=()

_bm_load() {
  local file="$_bm_dir/benchmarks.tsv" line header=true
  local -a f
  [ -f "$file" ] || { echo "benchmarks.sh: $file is missing" >&2; return 1; }
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    if $header; then header=false; continue; fi
    IFS=$'\t' read -r -a f <<< "$line"
    if [ "${#f[@]}" -ne "${#_bm_fields[@]}" ]; then
      echo "benchmarks.sh: bad row in $file (expected ${#_bm_fields[@]} tab-separated fields): $line" >&2
      return 1
    fi
    local i
    for i in "${!_bm_fields[@]}"; do
      local v=${f[$i]}
      [ "$v" = "-" ] && v=
      _BM["${f[0]},${_bm_fields[$i]}"]=$v
    done
    _BM_NAMES+=("${f[0]}")
  done < "$file"
}
_bm_load || return 1

bm_names() {
  local name
  for name in "${_BM_NAMES[@]}"; do
    if [ -z "${1:-}" ] || [ "${_BM[$name,phase]}" = "$1" ]; then
      printf '%s\n' "$name"
    fi
  done
}

bm_exists() { [ -n "${_BM[$1,name]+x}" ]; }

bm_get() {
  if ! bm_exists "$1"; then
    echo "bm_get: unknown benchmark '$1'" >&2
    return 1
  fi
  printf '%s' "${_BM[$1,$2]}"
}

bm_has_repo() { [ -n "$(bm_get "$1" repo_url)" ]; }

bm_repo_url() {
  local prefix var
  prefix=$(bm_get "$1" env_prefix) || return 1
  var=${prefix}_REPO_URL
  if [ -n "$prefix" ] && [ -n "${!var:-}" ]; then
    printf '%s' "${!var}"
  else
    bm_get "$1" repo_url
  fi
}

bm_commit() {
  local prefix var
  prefix=$(bm_get "$1" env_prefix) || return 1
  var=${prefix}_COMMIT
  if [ -n "$prefix" ] && [ -n "${!var:-}" ]; then
    printf '%s' "${!var}"
  else
    printf 'HEAD'
  fi
}

bm_report_file() { printf '%s-results.json' "$1"; }
