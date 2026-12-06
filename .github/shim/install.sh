#!/usr/bin/env bash
set -euo pipefail

temp="$RUNNER_TEMP"
[ "$RUNNER_OS" = "Windows" ] && temp="$(cygpath -u "$temp")"
dir="$temp/curl-shim"
mkdir -p "$dir"
cp "$(dirname "$0")/curl" "$dir/curl"
chmod +x "$dir/curl"

echo "REAL_CURL=$(command -v curl)" >>"$GITHUB_ENV"
if [ "$RUNNER_OS" = "Windows" ]; then
  cygpath -w "$dir" >>"$GITHUB_PATH"
else
  echo "$dir" >>"$GITHUB_PATH"
fi
