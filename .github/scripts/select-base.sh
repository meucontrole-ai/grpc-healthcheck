#!/usr/bin/env bash
# Picks the selection base: the PR target branch, or the last green marker refs/ci/green/<env>; never main.
# Usage: select-base.sh resolve | advance. Env: CI_ENV, GH_TOKEN, BASE_REF (pull requests), CI_MODE (advance).
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/gh-api.sh"
require_tools curl jq git
: "${CI_ENV:?CI_ENV is required (dev|homolog|prod)}"
cmd="${1:-resolve}"
marker="refs/ci/green/$CI_ENV"
head_sha=$(git rev-parse HEAD)

gitx() {
  if [ -n "${GH_TOKEN:-}" ]; then
    local auth
    auth=$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 -w0)
    echo "::add-mask::$auth"
    git -c "http.${GITHUB_SERVER_URL:-https://github.com}/.extraheader=AUTHORIZATION: basic $auth" "$@"
  else
    git "$@"
  fi
}

emit() {
  { echo "ref=$1"; echo "sha=$2"; echo "kind=$3"; } >> "${GITHUB_OUTPUT:-/dev/null}"
  echo "selection base: kind=$3 ref=${1:-none} sha=${2:-none}"
}

fetch_marker() {
  gitx fetch -q --no-tags origin "+$marker:$marker" 2>/dev/null && git rev-parse -q --verify "$marker^{commit}"
}

resolve() {
  if [ -n "${BASE_REF:-}" ]; then
    if [ "$BASE_REF" = main ]; then
      echo "::error::main is the rollback copy and is never a selection base" >&2
      emit "" "" unknown
      return
    fi
    gitx fetch -q --no-tags origin "+refs/heads/$BASE_REF:refs/remotes/origin/$BASE_REF" ||
      echo "::warning::fetch of $BASE_REF failed; the base may resolve unknown (full)" >&2
    local mb
    if mb=$(git merge-base HEAD "origin/$BASE_REF" 2>/dev/null); then
      emit "origin/$BASE_REF" "$mb" pr
    else
      emit "" "" unknown
    fi
    return
  fi
  local m prev
  if m=$(fetch_marker) && git merge-base --is-ancestor "$m" "$head_sha"; then
    emit "$marker" "$m" marker
  elif prev=$(git rev-parse -q --verify "HEAD^1^{commit}" 2> /dev/null); then
    echo "::notice::marker $marker missing or not an ancestor of this run: selecting against HEAD^1, the mode stays as resolved"
    emit "HEAD^1" "$prev" fallback
  else
    emit "" "" unknown
  fi
}

advance() {
  case "${CI_MODE:-}" in
    fast|full) ;;
    *) echo "marker not advanced: mode ${CI_MODE:-unset} never advances it"; return 0 ;;
  esac
  local m branch="${CI_ENV}"
  if m=$(fetch_marker) && [ "$m" != "$head_sha" ]; then
    gitx fetch -q --no-tags origin "+refs/heads/$branch:refs/remotes/origin/$branch" || true
    if ! git merge-base --is-ancestor "$m" "$head_sha" && git merge-base --is-ancestor "$m" "origin/$branch" 2>/dev/null; then
      echo "::warning::marker $marker is ahead of or diverged from this run; not moved"
      return 0
    fi
  fi
  gitx push -q origin "+$head_sha:$marker"
  echo "marker $marker -> $head_sha"
}

case "$cmd" in
  resolve) resolve ;;
  advance) advance ;;
  *) echo "usage: $0 resolve|advance" >&2; exit 2 ;;
esac
