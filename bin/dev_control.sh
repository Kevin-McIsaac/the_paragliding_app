#!/usr/bin/env bash
#
# Hot reload or restart an app started with bin/dev_supervise.sh, from any sandbox
# call. This script only writes to a FIFO in dev_data/ and waits for the flutter
# log evidence; the supervisor sends the signal from the app's own namespace.
#
#   bin/dev_control.sh reload        # hot reload (also: r)
#   bin/dev_control.sh restart       # hot restart (also: R)
#
# Optional second argument: timeout in seconds (default DEV_CONTROL_TIMEOUT or 30).
# The command is asynchronous in flutter, so success is asserted from a new
# "Reloaded N [of M] libraries" / "Restarted application in" line in
# dev_data/flutter.log, not from the write to the FIFO. A restart also waits for
# "App startup completed" so the UI is up when the command returns.
#
# Hot reload does not apply to profile or release builds.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEV_DATA="$REPO_ROOT/dev_data"
CTL_FIFO="$DEV_DATA/flutter.control"
CTL_LOG="$DEV_DATA/flutter.control.log"
LOG_FILE="$DEV_DATA/flutter.log"

print_help() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "${BASH_SOURCE[0]}"
}

action="${1:-}"
timeout_s="${2:-${DEV_CONTROL_TIMEOUT:-30}}"

case "$action" in
  -h|--help) print_help; exit 0 ;;
  r|reload)
    cmd=reload
    pattern='Reloaded [0-9]+( of [0-9]+)? libraries'
    settle_pattern=''
    ;;
  R|restart)
    cmd=restart
    pattern='Restarted application in'
    settle_pattern='App startup completed'
    ;;
  *)
    echo "ERROR: expected 'reload' (or 'r') or 'restart' (or 'R'), got '$action' (try --help)" >&2
    exit 1
    ;;
esac

if ! [[ "$timeout_s" =~ ^[0-9]+$ ]] || (( timeout_s < 1 )); then
  echo "ERROR: timeout must be a positive integer, got '$timeout_s'" >&2
  exit 1
fi

if [[ ! -p "$CTL_FIFO" ]]; then
  echo "ERROR: $CTL_FIFO not found - is the app running via bin/dev_supervise.sh?" >&2
  exit 1
fi

# Record where both logs end before sending. Only text written after these offsets
# can be evidence for this command; an older reload's line must not satisfy it.
before_size="$(stat -c %s "$LOG_FILE" 2>/dev/null || echo 0)"
ctl_before="$(stat -c %s "$CTL_LOG" 2>/dev/null || echo 0)"

# Opening a FIFO for writing blocks while no reader exists. The timeout turns a dead
# supervisor into an error instead of a hang.
if ! timeout 5 bash -c 'printf "%s\n" "$1" > "$2"' _ "$cmd" "$CTL_FIFO"; then
  echo "ERROR: could not write to $CTL_FIFO within 5s - is the supervisor job still running?" >&2
  exit 1
fi

fail_pattern='\.dart:[0-9]+:[0-9]+: Error:|Try again after fixing the above error|Error: Compilation failed|Reload was rejected|Failed to hot reload'

deadline=$((SECONDS + timeout_s))
while (( SECONDS < deadline )); do
  if [[ -f "$LOG_FILE" ]]; then
    now_size="$(stat -c %s "$LOG_FILE")"
    if (( now_size < before_size )); then
      echo "ERROR: $LOG_FILE was truncated while waiting for $cmd - a new run started." >&2
      exit 1
    fi
    if (( now_size > before_size )); then
      new_text="$(tail -c +$((before_size + 1)) "$LOG_FILE")"
      if grep -Eq "$fail_pattern" <<<"$new_text"; then
        echo "ERROR: flutter reported a $cmd failure:" >&2
        grep -E "$fail_pattern" <<<"$new_text" | tail -n 3 >&2
        echo "--- last 20 log lines ---" >&2
        tail -n 20 "$LOG_FILE" >&2
        exit 1
      fi
      if grep -Eq "$pattern" <<<"$new_text"; then
        if [[ -z "$settle_pattern" ]] || grep -Eq "$settle_pattern" <<<"$new_text"; then
          grep -E "$pattern" <<<"$new_text" | tail -n 1
          exit 0
        fi
      fi
    fi
  fi
  if [[ -f "$CTL_LOG" ]]; then
    now_ctl="$(stat -c %s "$CTL_LOG")"
    if (( now_ctl > ctl_before )); then
      new_ctl="$(tail -c +$((ctl_before + 1)) "$CTL_LOG")"
      if grep -Eq "$cmd (rejected|failed)" <<<"$new_ctl"; then
        echo "ERROR: supervisor refused $cmd:" >&2
        grep -E "$cmd (rejected|failed)" <<<"$new_ctl" | tail -n 1 >&2
        exit 1
      fi
    fi
  fi
  sleep 0.2
done

expected="$pattern"
if [[ -n "$settle_pattern" ]]; then
  expected="$pattern followed by $settle_pattern"
fi
echo "ERROR: no '$expected' in $LOG_FILE within ${timeout_s}s after sending $cmd." >&2
echo "--- last 20 log lines ---" >&2
tail -n 20 "$LOG_FILE" >&2 || true
echo "--- supervisor log ---" >&2
tail -n 5 "$CTL_LOG" >&2 || true
exit 1
