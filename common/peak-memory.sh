#!/bin/bash
# peak-memory.sh <command> [args...]
#
# Runs <command> and reports its peak memory use, then exits with the
# command's exit status. Standard input, output and error pass through.
#
# The report is one line, written to standard error (or appended to
# $PEAK_MEMORY_FILE when that is set):
#
#   PEAK_MEMORY_BYTES <bytes> (<method>)
#
# Methods:
#   cgroup  The command runs in its own transient systemd user scope, and the
#           line holds the scope's cgroup v2 memory.peak: the peak across the
#           command and every process it starts. Benchmarks that overlap each
#           get their own figure. Needs cgroup v2 and a systemd user session.
#   max-rss GNU /usr/bin/time's maximum resident set size. This is the peak of
#           the single largest process, so it understates a command that runs
#           several processes at once. It is the fallback when cgroup
#           accounting is not available.
#
# With neither available the command still runs and no line is written. Set
# PEAK_MEMORY_DISABLE=1 to skip measurement. collect-results.py scripts read
# these lines with common/peak_memory.py.
set -u

if [ "$#" -lt 1 ]; then
  echo "peak-memory.sh <command> [args...]" >&2
  exit 2
fi

if [ -n "${PEAK_MEMORY_DISABLE:-}" ]; then
  exec "$@"
fi

# The inner script runs inside the scope and reads the scope's own peak
# before the scope, and its cgroup, disappears.
# shellcheck disable=SC2016
inner='
"$@"; status=$?
cg=/sys/fs/cgroup$(sed -n "s/^0:://p" /proc/self/cgroup)
peak=$(cat "$cg/memory.peak" 2>/dev/null)
if [ -n "$peak" ]; then
  line="PEAK_MEMORY_BYTES $peak (cgroup)"
  if [ -n "${PEAK_MEMORY_FILE:-}" ]; then
    echo "$line" >> "$PEAK_MEMORY_FILE"
  else
    printf "\n%s\n" "$line" >&2
  fi
else
  echo "peak-memory.sh: memory.peak is not readable in $cg" >&2
fi
exit $status
'
probe='test -r "/sys/fs/cgroup$(sed -n "s/^0:://p" /proc/self/cgroup)/memory.peak"'

if [ "$(stat -fc %T /sys/fs/cgroup 2>/dev/null)" = cgroup2fs ] \
   && command -v systemd-run >/dev/null 2>&1 \
   && systemd-run --user --scope --quiet -p MemoryAccounting=yes \
        bash -c "$probe" >/dev/null 2>&1; then
  exec systemd-run --user --scope --quiet -p MemoryAccounting=yes \
    bash -c "$inner" peak-memory "$@"
fi

if [ -x /usr/bin/time ]; then
  time_out=$(mktemp)
  /usr/bin/time -f '%M' -o "$time_out" "$@"
  status=$?
  # The last line is the peak in kB; failures add a line before it.
  kb=$(tail -n 1 "$time_out")
  rm -f "$time_out"
  if [[ "$kb" =~ ^[0-9]+$ ]]; then
    line="PEAK_MEMORY_BYTES $((kb * 1024)) (max-rss)"
    if [ -n "${PEAK_MEMORY_FILE:-}" ]; then
      echo "$line" >> "$PEAK_MEMORY_FILE"
    else
      printf '\n%s\n' "$line" >&2
    fi
  fi
  exit "$status"
fi

exec "$@"
