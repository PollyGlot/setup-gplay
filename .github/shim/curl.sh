#!/usr/bin/env bash
set -euo pipefail

dir="$(dirname "$0")"
url="${!#}"
out=""
args=("$@")
for ((i = 0; i < ${#args[@]} - 1; i++)); do
  if [ "${args[i]}" = "-o" ]; then
    out="${args[i + 1]}"
  fi
done
printf '%q ' "$@" >>"$dir/argv.log"
echo >>"$dir/argv.log"
echo "$url" >>"$dir/calls.log"

case "${SHIM_MODE:-}:$url" in
  refuse-archive:*/gplay_*.tar.gz | refuse-archive:*/gplay_*.zip)
    echo "curl shim: refusing to download $url" >&2
    exit 22
    ;;
esac

if [[ "$url" == */checksums.txt ]]; then
  temp="$RUNNER_TEMP"
  [ "$RUNNER_OS" = "Windows" ] && temp="$(cygpath -u "$temp")"
  restored=()
  if [ -d "$temp/setup-gplay/cache" ]; then
    while IFS= read -r f; do
      restored+=("$f")
    done < <(find "$temp/setup-gplay/cache" -type f -name 'gplay_*')
  fi
  for f in "${restored[@]+"${restored[@]}"}"; do
    echo "$f" >>"$dir/restored.log"
    if [ "${SHIM_MODE:-}" = "poison-cache" ]; then
      printf 'poisoned' >"$f"
      echo "$f" >>"$dir/poisoned.log"
      echo "curl shim: poisoned the restored $f" >&2
    fi
  done
fi

"$REAL_CURL" "$@"
echo "ok $url" >>"$dir/calls.log"

if [ "${SHIM_MODE:-}" = "tamper-checksums" ] && [[ "$url" == */checksums.txt ]]; then
  sed -E -i.orig 's/^[0-9a-fA-F]{64}/ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff/' "$out"
  hashes="$(grep -cE '^[0-9a-fA-F]{64}[[:space:]]' "$out" || true)"
  fakes="$(grep -cE '^f{64}[[:space:]]' "$out" || true)"
  if [ "$hashes" = "0" ] || [ "$hashes" != "$fakes" ]; then
    echo "curl shim: tampering failed ($fakes of $hashes hashes replaced)" >&2
    exit 1
  fi
  echo "$hashes $out" >>"$dir/tampered.log"
  echo "curl shim: tampered every hash in $out" >&2
fi
