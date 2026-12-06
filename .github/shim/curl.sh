#!/usr/bin/env bash
set -euo pipefail

url="${!#}"
out=""
args=("$@")
for ((i = 0; i < ${#args[@]} - 1; i++)); do
  if [ "${args[i]}" = "-o" ]; then
    out="${args[i + 1]}"
  fi
done
echo "$url" >>"$(dirname "$0")/calls.log"

case "${SHIM_MODE:-}:$url" in
  refuse-archive:*/gplay_*.tar.gz | refuse-archive:*/gplay_*.zip)
    echo "curl shim: refusing to download $url" >&2
    exit 22
    ;;
esac

"$REAL_CURL" "$@"

if [ "${SHIM_MODE:-}" = "tamper-checksums" ] && [[ "$url" == */checksums.txt ]]; then
  sed -E -i.orig 's/^[0-9a-fA-F]{64}/ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff/' "$out"
  echo "curl shim: tampered every hash in $out" >&2
fi
