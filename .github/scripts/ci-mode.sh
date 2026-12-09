#!/usr/bin/env bash
# Resolves the CI mode (fast|full) and writes it to GITHUB_OUTPUT; fast is the default everywhere, full only by the ci:full label or a dispatch with mode=full.
# Env: CI_ENV EVENT_NAME GH_TOKEN REPO HEAD_SHA PR_NUMBER DISPATCH_MODE SHARDS.
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/gh-api.sh"
require_tools curl jq git
: "${CI_ENV:?}" "${EVENT_NAME:?}" "${REPO:?}" "${HEAD_SHA:?}"

notes=()
note() { notes+=("$1"); echo "ci-mode: $1"; }

mode=fast
pr="${PR_NUMBER:-}"
if [ -z "$pr" ] && [ "$EVENT_NAME" = push ]; then
  if body=$(api GET "repos/$REPO/commits/$HEAD_SHA/pulls"); then
    pr=$(printf '%s' "$body" | jq -r --arg env "$CI_ENV" '[.[] | select(.base.ref == $env and .merged_at != null)][0].number // empty')
    [ -n "$pr" ] || note "merged pull request not found for $HEAD_SHA"
  else
    note "pull requests of $HEAD_SHA unreadable: staying fast"
  fi
fi

if [ -n "$pr" ]; then
  if body=$(api GET "repos/$REPO/issues/$pr"); then
    if printf '%s' "$body" | jq -e '[.labels[].name] | index("ci:full")' > /dev/null; then
      mode=full
      note "label ci:full on #$pr"
    fi
  else
    note "labels of pull request #$pr unreadable: staying fast"
  fi
fi

if [ "$EVENT_NAME" = workflow_dispatch ] && [ -n "${DISPATCH_MODE:-}" ]; then
  case "$DISPATCH_MODE" in
    fast|full)
      if [ "$DISPATCH_MODE" = full ] || [ "$mode" != full ]; then mode="$DISPATCH_MODE"; fi
      note "dispatch mode $DISPATCH_MODE"
      ;;
    *) note "invalid dispatch mode '$DISPATCH_MODE' ignored" ;;
  esac
fi

if [ "${BASE_KIND:-unknown}" = unknown ] || [ -z "${BASE_SHA:-}" ]; then
  note "selection base unknown: staying $mode, no tests are selected"
fi

shards=1
if [ "$mode" = full ]; then
  shards="${SHARDS:-1}"
  case "$shards" in 1|2|3) ;; *) note "CI_SHARDS '$shards' outside 1..3, using 1"; shards=1 ;; esac
fi
shard_list="[$(seq -s, 1 "$shards")]"
flag() { if "$@"; then echo true; else echo false; fi; }

out="${GITHUB_OUTPUT:-/dev/null}"
{
  echo "mode=$mode"
  echo "run=true"
  echo "affected=$(flag test "$mode" = fast)"
  echo "full=$(flag test "$mode" = full)"
  echo "race=$(flag test "$mode" = full)"
  echo "typed=$(flag test "$mode" = full)"
  echo "shards=$shards"
  echo "shard_list=$shard_list"
} >> "$out"

{
  echo "### CI mode: $mode"
  echo ""
  echo "| | |"
  echo "| --- | --- |"
  echo "| environment | $CI_ENV |"
  echo "| event | $EVENT_NAME |"
  echo "| base | ${BASE_KIND:-unknown} ${BASE_SHA:-} |"
  echo "| shards | $shards |"
  for n in "${notes[@]}"; do echo "| note | $n |"; done
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
echo "mode=$mode shards=$shards"
