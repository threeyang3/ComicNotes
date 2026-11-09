#!/usr/bin/env bash
# Synthetic application regressions; no browser or real account credentials.
set -euo pipefail
umask 077

if [[ "$(uname -s)" != Darwin ]]; then
  printf '%s\n' 'Cloud authorization regressions require macOS; refusing to skip them.' >&2
  exit 1
fi
command -v python3 >/dev/null
cd "$(dirname "$0")/../apps/comicnotes"
reports="$(mktemp -d "${TMPDIR:-/tmp}/manjian-cloud-auth.XXXXXX")"
trap 'rm -rf "$reports"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

run_regression() {
  local define="$1" file="$2" name="$3"
  local report="$reports/$define.json"
  flutter test --dart-define="$define=true" \
    "$file" --plain-name "$name" --reporter expanded \
    --file-reporter "json:$report"
  # A skipped test exits successfully. Require this exact test to have run.
  python3 - "$report" "$name" <<'PY'
import json
import sys

report, name = sys.argv[1:]
with open(report, encoding="utf-8") as stream:
    events = [json.loads(line) for line in stream if line.strip()]
started = [event["test"]["id"] for event in events
           if event.get("type") == "testStart" and event["test"]["name"] == name]
if len(started) != 1:
    sys.exit(f"Expected exactly one execution of cloud authorization regression: {name}")
finished = [event for event in events
            if event.get("type") == "testDone" and event["testID"] == started[0]]
if (len(finished) != 1 or finished[0].get("result") != "success"
        or finished[0].get("skipped") is not False or finished[0].get("hidden") is not False):
    sys.exit(f"Cloud authorization regression did not execute successfully (missing, skipped or failed): {name}")
if not any(event.get("type") == "done" and event.get("success") is True for event in events):
    sys.exit("Cloud authorization test run did not finish successfully")
print(f"Confirmed execution: {name}")
PY
}

run_regression MANJIAN_CLOUD_AUTH_PREVIEW \
  test/pan115_acceptance_test.dart \
  '115 preserves an annotated CBZ through reauthorization and restart'
run_regression MANJIAN_CLOUD_AUTH_LOCAL_INSTALL \
  test/account_controller_test.dart \
  'daily quick auth restores a personal Baidu account before any login'
