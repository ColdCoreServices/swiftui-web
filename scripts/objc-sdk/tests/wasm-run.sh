#!/usr/bin/env bash
# wasm-run.sh <wasmtime> <program.wasm>: runs the program under that wasmtime with threads and exceptions on, and kills
# it when it has not exited after TEST_SECONDS (default 120), so a deadlock fails the test instead of holding the job.
# Exits with the program's status, or 124 after printing "no exit after N s" when it was killed.
set -uo pipefail
wasmtime="${1:?usage: wasm-run.sh <wasmtime> <program.wasm>}"
program="${2:?usage: wasm-run.sh <wasmtime> <program.wasm>}"
seconds="${TEST_SECONDS:-120}"
stopped="$(mktemp)"
trap 'rm -f "$stopped"' EXIT

"$wasmtime" run -W exceptions=y,threads=y,shared-memory=y -S threads=y "$program" &
pid=$!
(
  for _ in $(seq "$seconds"); do
    sleep 1
    kill -0 "$pid" 2>/dev/null || exit 0
  done
  echo stopped > "$stopped"
  kill -9 "$pid" 2>/dev/null
) &
watchdog=$!
rc=0
wait "$pid" || rc=$?
wait "$watchdog"
if [ -s "$stopped" ]; then
  echo "no exit after $seconds s" >&2
  exit 124
fi
exit "$rc"
