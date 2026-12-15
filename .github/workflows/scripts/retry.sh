#!/bin/bash
# Helpers to retry CI commands that fail because of flaky infrastructure
# (rate-limited Maven repositories, emulators or simulators that hang, ...).
#
# Source this file, then use:
#
#   retry <attempts> <timeout-seconds> <command...>
#
# Each attempt is killed (including all of its child processes) once it runs
# longer than <timeout-seconds>, so a hanging attempt doesn't use up the whole
# job timeout. If a function named `retry_cleanup` is defined, it is called
# between attempts (e.g. to reset the emulator connection). If a function named
# `retry_on_timeout` is defined, it is called when an attempt times out, before
# the attempt is killed (e.g. to print what the hanging process is doing).

# Sends a signal to a process and all of its descendants, children first.
_retry_kill_tree() {
  local pid=$1 sig=${2:-TERM} child
  for child in $(pgrep -P "$pid" 2>/dev/null); do
    _retry_kill_tree "$child" "$sig"
  done
  kill "-$sig" "$pid" 2>/dev/null || true
}

# run_with_timeout <seconds> <command...>
# Runs the command and returns its exit code, or 124 if it timed out.
run_with_timeout() {
  local seconds=$1
  shift
  local marker
  marker=$(mktemp)
  rm -f "$marker"

  "$@" &
  local pid=$!
  (
    sleep "$seconds"
    touch "$marker"
    echo "::warning::Timed out after ${seconds}s: $*"
    if declare -F retry_on_timeout > /dev/null; then
      retry_on_timeout || true
    fi
    _retry_kill_tree "$pid" TERM
    sleep 15
    _retry_kill_tree "$pid" KILL
  ) &
  local watchdog=$!

  local status=0
  wait "$pid" || status=$?
  _retry_kill_tree "$watchdog" TERM
  wait "$watchdog" 2>/dev/null || true

  if [ -e "$marker" ]; then
    rm -f "$marker"
    return 124
  fi
  return $status
}

# retry <attempts> <timeout-seconds> <command...>
retry() {
  local attempts=$1 seconds=$2
  shift 2
  local attempt=1 status
  while true; do
    echo "Attempt $attempt/$attempts (timeout ${seconds}s): $*"
    status=0
    run_with_timeout "$seconds" "$@" || status=$?
    if [ $status -eq 0 ]; then
      if [ $attempt -gt 1 ]; then
        echo "::warning::Succeeded on attempt $attempt/$attempts after earlier failure(s): $*"
      fi
      return 0
    fi
    if [ $attempt -ge $attempts ]; then
      echo "::error::Failed after $attempt attempt(s), last exit code $status: $*"
      return $status
    fi
    if [ $status -eq 124 ]; then
      echo "::warning::Attempt $attempt/$attempts timed out after ${seconds}s, retrying: $*"
    else
      echo "::warning::Attempt $attempt/$attempts failed with exit code $status, retrying: $*"
    fi
    if declare -F retry_cleanup > /dev/null; then
      retry_cleanup || true
    fi
    attempt=$((attempt + 1))
  done
}
