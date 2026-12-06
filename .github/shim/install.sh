#!/usr/bin/env bash
set -euo pipefail

temp="$RUNNER_TEMP"
[ "$RUNNER_OS" = "Windows" ] && temp="$(cygpath -m "$temp")"
dir="$temp/curl-shim"
mkdir -p "$dir"
cp "$(dirname "$0")/curl.sh" "$dir/curl.sh"

printf 'curl() { REAL_CURL=%q bash %q "$@"; }\n' "$(command -v curl)" "$dir/curl.sh" >"$dir/env.sh"
{
  echo "BASH_ENV=$dir/env.sh"
  echo "SHIM_MODE=${1:-}"
} >>"$GITHUB_ENV"
