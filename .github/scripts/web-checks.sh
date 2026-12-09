#!/usr/bin/env bash
# Runs a Go repository's web app checks (install, then lint, typecheck, build and Vitest at once) in the background of the gate job.
# Usage: web-checks.sh start|wait. Env: CI_WEB_DIR, AFFECTED, BASE_SHA, RUNNER_TEMP.
set -euo pipefail

: "${CI_WEB_DIR:?CI_WEB_DIR is required}"
state="${RUNNER_TEMP:-/tmp}/web-checks"

run() {
  cd "$CI_WEB_DIR"
  local rc=0 name pid
  npm ci --prefer-offline --no-audit --no-fund || rc=$?
  if [ "$rc" = 0 ]; then
    local tests=(--maxWorkers=2 --testTimeout=30000 --hookTimeout=30000 --teardownTimeout=10000 --passWithNoTests)
    local related=()
    if [ "${AFFECTED:-false}" = true ]; then
      mapfile -t related < <(git diff --relative --name-only --diff-filter=d "${BASE_SHA:-HEAD}" HEAD -- . | grep -E '\.(test|spec)\.[cm]?[jt]sx?$' || true)
    fi
    local -A pids=()
    for name in lint typecheck build; do
      (set -o pipefail; nice -n 10 npm run "$name" --if-present 2>&1 | sed "s/^/[$name] /") &
      pids[$name]=$!
    done
    if [ "${AFFECTED:-false}" = true ] && [ "${#related[@]}" -eq 0 ]; then
      (echo "no changed tests selected" | sed "s/^/[test] /") &
    else
      (set -o pipefail; nice -n 10 npx vitest run "${tests[@]}" "${related[@]}" 2>&1 | sed "s/^/[test] /") &
    fi
    pids[test]=$!
    for name in "${!pids[@]}"; do
      pid=${pids[$name]}
      wait "$pid" || { echo "::error::web $name failed"; rc=1; }
    done
  fi
  echo "$rc" > "$state/rc"
}

start() {
  rm -rf "$state"
  mkdir -p "$state"
  nohup bash "${BASH_SOURCE[0]}" run > "$state/log" 2>&1 < /dev/null &
  echo "$!" > "$state/pid"
  echo "web checks started in $CI_WEB_DIR"
}

finish() {
  [ -f "$state/pid" ] || { echo "::error::web checks were never started"; exit 1; }
  local pid
  pid=$(cat "$state/pid")
  while [ ! -f "$state/rc" ] && kill -0 "$pid" 2> /dev/null; do sleep 1; done
  cat "$state/log"
  [ -f "$state/rc" ] || { echo "::error::web checks died without a result (killed, maybe out of memory)"; exit 1; }
  exit "$(cat "$state/rc")"
}

case "${1:-}" in
  start) start ;;
  run) run ;;
  wait) finish ;;
  *) echo "usage: $0 start|wait" >&2; exit 2 ;;
esac
