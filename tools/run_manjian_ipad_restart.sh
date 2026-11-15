#!/usr/bin/env bash
set -euo pipefail
umask 077

interrupt=false
if [[ "${1:-}" == --interrupt ]]; then
  interrupt=true
  shift
fi
if (( $# > 2 )); then
  printf '%s\n' 'Usage: bash tools/run_manjian_ipad_restart.sh [--interrupt] [iPad-device-type-id [iOS-runtime-id]]' >&2
  exit 2
fi

app_dir="$(cd "$(dirname "$0")/../apps/comicnotes" && pwd)"
device_type="${1:-com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB}"
run="$(uuidgen)"
device=''
test_pid=''
cleanup() {
  local status=$?
  trap - EXIT
  trap '' HUP INT TERM
  if [[ -n "$test_pid" ]]; then
    kill -TERM "$test_pid" 2>/dev/null || :
    wait "$test_pid" 2>/dev/null || :
  fi
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" 2>/dev/null || :
    if ! xcrun simctl delete "$device"; then
      printf '%s\n' 'Could not remove this run’s temporary iPad simulator.' >&2
      status=1
    fi
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ $# == 2 ]]; then
  device="$(xcrun simctl create "Manjian acceptance $run" "$device_type" "$2")"
else
  device="$(xcrun simctl create "Manjian acceptance $run" "$device_type")"
fi
xcrun simctl bootstatus "$device" -b
unset COMICNOTES_DEVELOPMENT_AUTH BAIDU_CLIENT_ID BAIDU_CLIENT_SECRET BAIDU_SCOPE
cd "$app_dir"

run_phase() {
  printf 'iPad acceptance phase: %s\n' "$1"
  # Flutter normally uninstalls after each integration test. Preserve the
  # sandbox between phases; the EXIT trap removes this simulator entirely.
  local args=(test --no-pub --no-uninstall -d "$device" --reporter expanded
    --dart-define=MANJIAN_IPAD_PRIVATE_TEST=true
    --dart-define=MANJIAN_IPAD_SMOKE_RUN="$run"
    --dart-define=MANJIAN_IPAD_SMOKE_PHASE="$1"
    integration_test/ipad_reader_smoke_test.dart)
  if [[ "$1" == interrupt ]]; then
    flutter "${args[@]}" &
    test_pid=$!
  else
    flutter "${args[@]}"
  fi
}

fail() {
  printf '%s\n' "$1" >&2
  exit 1
}

if [[ "$interrupt" == true ]]; then
  bundle=com.manjian.preview.ipad
  checkpoint=''
  # Include a clean Xcode build and the simulator's test-runner attachment.
  deadline=$((SECONDS + 420))
  run_phase interrupt
  while [[ ! -s "$checkpoint" ]]; do
    kill -0 "$test_pid" 2>/dev/null || fail 'The iPad test exited before writing a partial-download checkpoint.'
    (( SECONDS < deadline )) || fail 'Timed out waiting for the iPad download checkpoint.'
    if [[ -z "$checkpoint" ]] && container="$(xcrun simctl get_app_container "$device" "$bundle" data 2>/dev/null)"; then
      checkpoint="$container/tmp/manjian-ipad-smoke.$run/reading.json"
    fi
    sleep 1
  done
  runner_pid="$(plutil -extract pid raw -o - "$checkpoint")"
  operation="$(plutil -extract operationId raw -o - "$checkpoint")"
  written="$(plutil -extract written raw -o - "$checkpoint")"
  size="$(plutil -extract size raw -o - "$checkpoint")"
  [[ "$runner_pid" =~ ^[1-9][0-9]*$ && "$operation" =~ ^[0-9a-f-]{36}$ && "$written" =~ ^[0-9]+$ && "$size" =~ ^[0-9]+$ ]] || fail 'Invalid iPad download checkpoint.'
  (( written > 0 && written < size )) || fail 'The transfer was not partial.'
  part="$(dirname "$checkpoint")/offline/staging/$operation.part"
  [[ "$(stat -f '%z' "$part")" == "$written" ]] || fail 'The staged file does not match the partial transfer.'
  kill -0 "$runner_pid" 2>/dev/null || fail 'Runner had already exited before the interruption.'
  kill -0 "$test_pid" 2>/dev/null || fail 'The Flutter harness had already exited.'
  printf '%s\n' 'Terminating the live download. Flutter will report this phase as incomplete.'
  xcrun simctl terminate "$device" "$bundle"
  deadline=$((SECONDS + 30))
  while kill -0 "$runner_pid" 2>/dev/null || kill -0 "$test_pid" 2>/dev/null; do
    (( SECONDS < deadline )) || fail 'The interrupted Runner or Flutter harness did not exit.'
    sleep 1
  done
  [[ -s "$checkpoint" && "$(stat -f '%z' "$part")" == "$written" ]] || fail 'The partial transfer did not survive Runner termination.'
  printf 'Simulator terminated Runner PID %s at %s of %s bytes.\n' "$runner_pid" "$written" "$size"
  result=0
  wait "$test_pid" || result=$?
  test_pid=''
  # The checkpoint was committed while the test was still waiting for a kill.
  # Flutter 3.44.9 reports no completed tests (79) after losing this Runner.
  [[ "$result" == 79 ]] || fail "Unexpected Flutter exit after Runner termination: $result"
  run_phase resumeInterrupted
else
  run_phase write
  run_phase resume
fi
