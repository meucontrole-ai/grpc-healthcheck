#!/usr/bin/env bash
# Sourced helper: GitHub REST calls with curl and jq (runners have no gh). Env: GH_TOKEN, GITHUB_API_URL, GITHUB_API_VERSION.

require_tools() {
  local t missing=()
  for t in "$@"; do command -v "$t" >/dev/null 2>&1 || missing+=("$t"); done
  [ "${#missing[@]}" -eq 0 ] || { echo "::error::required tools missing on this runner: ${missing[*]}" >&2; exit 1; }
}

api_raw() {
  local method=$1 path=${2#/} json=${3:-} url tmp
  : "${GH_TOKEN:?GH_TOKEN is required}"
  url="${GITHUB_API_URL:-https://api.github.com}/$path"
  tmp=$(mktemp)
  local args=(-sS -o "$tmp" -w '%{http_code}' -X "$method" -K -
    -H 'Accept: application/vnd.github+json' -H "X-GitHub-Api-Version: ${GITHUB_API_VERSION:-2022-11-28}")
  [ -z "$json" ] || args+=(-H 'Content-Type: application/json' --data-binary "$json")
  API_CODE=$(printf 'header = "Authorization: Bearer %s"\n' "$GH_TOKEN" | curl "${args[@]}" "$url") || {
    rm -f "$tmp"; API_CODE=000; API_BODY=""
    echo "::error::GitHub API $method /$path: request failed (no HTTP response)" >&2
    return 1
  }
  API_BODY=$(cat "$tmp")
  rm -f "$tmp"
}

api_fail() {
  local msg
  msg=$(printf '%s' "$API_BODY" | jq -r '.message // empty' 2>/dev/null || true)
  echo "::error::GitHub API $1 /${2#/}: HTTP $API_CODE${msg:+: $msg}" >&2
}

api() {
  api_raw "$@" || return 1
  case "$API_CODE" in
    2??) printf '%s' "$API_BODY" ;;
    *) api_fail "$1" "$2"; return 1 ;;
  esac
}

api_optional() {
  api_raw "$@" || return 1
  case "$API_CODE" in
    2??) printf '%s' "$API_BODY" ;;
    404) return 0 ;;
    *) api_fail "$1" "$2"; return 1 ;;
  esac
}

api_paginate() {
  local path=${1#/} url pages=() hdr tmp code
  : "${GH_TOKEN:?GH_TOKEN is required}"
  url="${GITHUB_API_URL:-https://api.github.com}/$path"
  case "$path" in *\?*) url="$url&per_page=100" ;; *) url="$url?per_page=100" ;; esac
  hdr=$(mktemp)
  tmp=$(mktemp)
  while [ -n "$url" ]; do
    code=$(printf 'header = "Authorization: Bearer %s"\n' "$GH_TOKEN" | curl -sS -o "$tmp" -D "$hdr" -w '%{http_code}' -K - \
      -H 'Accept: application/vnd.github+json' -H "X-GitHub-Api-Version: ${GITHUB_API_VERSION:-2022-11-28}" "$url") || {
      rm -f "$hdr" "$tmp"
      echo "::error::GitHub API GET /$path: request failed (no HTTP response)" >&2
      return 1
    }
    case "$code" in
      2??) pages+=("$(cat "$tmp")") ;;
      *)
        API_CODE=$code API_BODY=$(cat "$tmp")
        rm -f "$hdr" "$tmp"
        api_fail GET "$path"
        return 1
        ;;
    esac
    url=$(grep -i '^link:' "$hdr" | tr ',' '\n' | sed -n 's/.*<\([^>]*\)>; *rel="next".*/\1/p' | head -1)
  done
  rm -f "$hdr" "$tmp"
  printf '%s\n' "${pages[@]}" | jq -s 'add'
}
