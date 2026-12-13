#!/bin/bash
# peak-memory.sh <command> [args...]
#
# Runs <command> and reports its peak memory use, then exits with the
# command's exit status. Standard input, output and error pass through.
#
# The report is one line, written to standard error (or appended to
# $PEAK_MEMORY_FILE when that is set):
#
#   PEAK_MEMORY_BYTES <bytes> (cgroup)
#
# The command runs in its own transient systemd user scope, and the line holds
# the scope's cgroup v2 memory.peak: the peak across the command and every
# process it starts. Benchmarks that overlap each get their own figure. This
# needs cgroup v2 and a systemd user session (XDG_RUNTIME_DIR and the user
# bus must be set, which a plain cron job does not do).
#
# There is no fallback. When the scope is not available the command still runs
# but nothing is measured and no line is written, so the report carries no
# memory figures. Set PEAK_MEMORY_DISABLE=1 to skip measurement.
#
# peak-memory.sh --check exits 0 if measurement is available, 1 if not.
# collect-results.py scripts read the lines with common/peak_memory.py.
set -u

# shellcheck disable=SC2016
probe='test -r "/sys/fs/cgroup$(sed -n "s/^0:://p" /proc/self/cgroup)/memory.peak"'

peak_memory_available() {
  [ -z "${PEAK_MEMORY_DISABLE:-}" ] \
    && [ "$(stat -fc %T /sys/fs/cgroup 2>/dev/null)" = cgroup2fs ] \
    && command -v systemd-run >/dev/null 2>&1 \
    && systemd-run --user --scope --quiet -p MemoryAccounting=yes \
         bash -c "$probe" >/dev/null 2>&1
}

if [ "${1:-}" = "--check" ]; then
  peak_memory_available
  exit $?
fi

if [ "$#" -lt 1 ]; then
  echo "peak-memory.sh <command> [args...] | --check" >&2
  exit 2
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
if peak_memory_available; then
  exec systemd-run --user --scope --quiet -p MemoryAccounting=yes \
    bash -c "$inner" peak-memory "$@"
fi

exec "$@"
