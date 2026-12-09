#!/usr/bin/env bash
# Installs pinned vxc, vtc and shinsoku into the runner tool dir (cached per version or SHA) and adds them to PATH.
# Usage: install-tools.sh vxc|vtc|shinsoku...  Overrides: VXC_VERSION, VTC_SHA, SHINSOKU_SHA, CI_TOOLS_DIR.
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/gh-api.sh"
require_tools curl jq git

VXC_VERSION="${VXC_VERSION:-v0.1.0}"
VTC_SHA="${VTC_SHA:-131362eb4e9bc6e4dd7319419259bd9bfd9c5c7a}"
SHINSOKU_SHA="${SHINSOKU_SHA:-f8cedb1ffb6428a5bc2d0b2ea4ae967c4f861e6b}"
tools_dir="${CI_TOOLS_DIR:-${RUNNER_TOOL_CACHE:-$HOME/.cache}/ci-tools}"
export GOTOOLCHAIN="${GOTOOLCHAIN:-auto}"

[ "$#" -gt 0 ] || { echo "usage: $0 vxc|vtc|shinsoku..." >&2; exit 2; }
command -v go >/dev/null || { echo "::error::go is required to build the tools; run setup-go first" >&2; exit 1; }
mkdir -p "$tools_dir"

publish() {
  local staged=$1 final=$2
  if [ -d "$final" ]; then rm -rf "$staged"; else mv "$staged" "$final" 2>/dev/null || rm -rf "$staged"; fi
  [ -d "$final" ] || { echo "::error::could not publish $final" >&2; exit 1; }
}

add_to_path() {
  if [ -n "${GITHUB_PATH:-}" ]; then echo "$1" >> "$GITHUB_PATH"; else echo "export PATH=\"$1:\$PATH\""; fi
}

build_from_sha() {
  local repo=$1 sha=$2 name=$3 final=$4 src staged
  src=$(mktemp -d "$tools_dir/src.XXXXXX")
  staged=$(mktemp -d "$tools_dir/stage.XXXXXX")
  trap 'rm -rf "$src"' RETURN
  git -C "$src" init -q .
  git -C "$src" fetch -q --depth 1 "https://github.com/versatile-sh/$repo.git" "$sha"
  git -C "$src" checkout -q FETCH_HEAD
  [ "$(git -C "$src" rev-parse HEAD)" = "$sha" ] || { echo "::error::$repo checkout is not $sha" >&2; exit 1; }
  (cd "$src" && GOFLAGS=-trimpath go build -o "$staged/$name" ./cmd/shinsoku)
  publish "$staged" "$final"
}

for tool in "$@"; do
  case "$tool" in
    vxc)
      final="$tools_dir/vxc-$VXC_VERSION"
      if [ ! -x "$final/vxc" ] || [ ! -x "$final/vxc-typed" ]; then
        staged=$(mktemp -d "$tools_dir/stage.XXXXXX")
        GOBIN="$staged" GOFLAGS=-trimpath go install "vxc.versatile.sh/cmd/vxc@$VXC_VERSION" "vxc.versatile.sh/cmd/vxc/vxc-typed@$VXC_VERSION"
        publish "$staged" "$final"
      fi
      [ "$("$final/vxc" version)" = "vxc ${VXC_VERSION}" ] || { echo "::error::unexpected vxc version" >&2; exit 1; }
      add_to_path "$final"
      ;;
    vtc)
      final="$tools_dir/vtc-$VTC_SHA"
      [ -x "$final/vtc" ] || build_from_sha vtc "$VTC_SHA" vtc "$final"
      "$final/vtc" help check >/dev/null 2>&1 || { echo "::error::$final/vtc is not the vtc program" >&2; exit 1; }
      add_to_path "$final"
      ;;
    shinsoku)
      final="$tools_dir/shinsoku-$SHINSOKU_SHA"
      [ -x "$final/shinsoku" ] || build_from_sha shinsoku "$SHINSOKU_SHA" shinsoku "$final"
      "$final/shinsoku" bin >/dev/null 2>&1 || { echo "::error::$final/shinsoku is not the task runner" >&2; exit 1; }
      add_to_path "$final"
      ;;
    *)
      echo "unknown tool: $tool" >&2
      exit 2
      ;;
  esac
done
