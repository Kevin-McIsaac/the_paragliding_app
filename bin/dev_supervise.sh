#!/usr/bin/env bash
#
# Run the app in a long-lived managed job and accept hot reload/restart commands
# without signalling it from another sandbox call.
#
#   bin/dev_supervise.sh [bin/dev_run.sh flags]
#
# Starts bin/dev_run.sh --background and then reads one command per line from
# dev_data/flutter.control:
#
#   reload    hot reload  (SIGUSR1 to flutter)
#   restart   hot restart (SIGUSR2 to flutter)
#   stop      stop the app, then exit
#
# Send commands with bin/dev_control.sh, which also waits for flutter's log
# evidence. The supervisor, not the caller, sends every signal: the DSH sandbox
# gives each command its own PID namespace, so a pid written by this job is
# invisible to another call. Keep this job alive for the session; the app runs in
# the job's cgroup and stops when the job stops.
#
# Supervisor actions are logged to dev_data/flutter.control.log.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEV_DATA="$REPO_ROOT/dev_data"
PID_FILE="$DEV_DATA/flutter.pid"
CTL_FIFO="$DEV_DATA/flutter.control"
CTL_LOG="$DEV_DATA/flutter.control.log"
LOCK_FILE="$DEV_DATA/flutter.supervise.lock"

mkdir -p "$DEV_DATA"
# One supervisor per checkout. The lock is a kernel advisory lock, so it also holds
# across sandbox PID namespaces where the pid file cannot be checked.
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  echo "ERROR: another bin/dev_supervise.sh is already running (lock: $LOCK_FILE)" >&2
  exit 1
fi
# A FIFO left by a killed supervisor has no reader. Remove it before recreating.
rm -f "$CTL_FIFO"
mkfifo "$CTL_FIFO"
: > "$CTL_LOG"

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$CTL_LOG"; }
trap 'rm -f "$CTL_FIFO"' EXIT

# O_RDWR keeps a writer open, so read never sees EOF when a client closes.
exec 3<>"$CTL_FIFO"

log "starting app"
if ! "$REPO_ROOT/bin/dev_run.sh" --background "$@" 9>&-; then
  log "dev_run.sh failed to start the app"
  exit 1
fi
log "app ready (pid $(cat "$PID_FILE" 2>/dev/null || echo unknown))"

send_signal() { # name signal
  local name="$1" sig="$2" pid
  if [[ ! -s "$PID_FILE" ]]; then
    log "$name rejected: no pid file"
    return 1
  fi
  pid="$(cat "$PID_FILE")"
  if ! kill -0 "$pid" 2>/dev/null; then
    log "$name rejected: flutter pid $pid is not alive"
    return 1
  fi
  if ! kill "-$sig" "$pid" 2>/dev/null; then
    log "$name failed: kill -$sig $pid"
    return 1
  fi
  log "$name sent to flutter pid $pid"
}

while IFS= read -r cmd <&3; do
  case "$cmd" in
    reload) send_signal reload USR1 || true ;;
    restart) send_signal restart USR2 || true ;;
    stop)
      send_signal stop TERM || true
      log "supervisor exiting"
      exit 0
      ;;
    '') ;;
    *) log "unknown command: $cmd" ;;
  esac
done

log "control FIFO closed"
