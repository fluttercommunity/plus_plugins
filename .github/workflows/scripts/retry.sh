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
#
#   run_with_stall_watchdog <seconds> <pattern> <command...>
#
# Kills the command once the last line of its output matches <pattern> and no
# new output has appeared for <seconds>, to catch a step that is known to hang
# (e.g. installing an app on an emulator) long before the attempt timeout.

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

# run_with_stall_watchdog <seconds> <pattern> <command...>
# Runs the command and returns its exit code, or 125 if it stalled: the last
# line of its output matched the extended regex <pattern> and no new output
# appeared for <seconds>.
run_with_stall_watchdog() {
  local seconds=$1 pattern=$2
  shift 2
  local log marker
  log=$(mktemp)
  marker=$(mktemp)
  rm -f "$marker"

  "$@" > >(tee "$log") 2>&1 &
  local pid=$!
  (
    local size last_size="" idle=0
    while sleep 10; do
      size=$(wc -c < "$log")
      if [ "$size" = "$last_size" ]; then
        idle=$((idle + 10))
      else
        idle=0
        last_size=$size
      fi
      if [ $idle -ge "$seconds" ] && tail -n 1 "$log" | grep -qE "$pattern"; then
        touch "$marker"
        echo
        echo "::warning::No output for ${idle}s after \"$(tail -n 1 "$log" | tr -d '\r')\", stopping: $*"
        if declare -F retry_on_timeout > /dev/null; then
          retry_on_timeout || true
        fi
        _retry_kill_tree "$pid" TERM
        sleep 15
        _retry_kill_tree "$pid" KILL
        break
      fi
    done
  ) &
  local watchdog=$!

  local status=0
  wait "$pid" || status=$?
  _retry_kill_tree "$watchdog" TERM
  wait "$watchdog" 2>/dev/null || true
  # Give tee a moment to write the rest of the output.
  sleep 1
  rm -f "$log"

  if [ -e "$marker" ]; then
    rm -f "$marker"
    return 125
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
    elif [ $status -eq 125 ]; then
      echo "::warning::Attempt $attempt/$attempts stalled, retrying: $*"
    else
      echo "::warning::Attempt $attempt/$attempts failed with exit code $status, retrying: $*"
    fi
    if declare -F retry_cleanup > /dev/null; then
      retry_cleanup || true
    fi
    attempt=$((attempt + 1))
  done
}
