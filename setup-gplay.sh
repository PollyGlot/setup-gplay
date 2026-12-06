#!/usr/bin/env bash
set -euo pipefail

readonly REPO="PollyGlot/google-play-cli"
readonly VERSION_RE='^v?([0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?)$'

die() {
  echo "::error title=setup-gplay::$*" >&2
  exit 1
}

fetch() {
  local out="$1" url="$2"
  shift 2
  curl --fail --silent --show-error --location \
    --proto '=https' --proto-redir '=https' --tlsv1.2 \
    --retry 3 --connect-timeout 20 \
    "$@" -o "$out" "$url"
}

native_path() {
  if [ "$RUNNER_OS" = "Windows" ]; then
    cygpath -w "$1"
  else
    printf '%s\n' "$1"
  fi
}

unix_path() {
  if [ "$RUNNER_OS" = "Windows" ]; then
    cygpath -u "$1"
  else
    printf '%s\n' "$1"
  fi
}

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print tolower($1)}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print tolower($1)}'
  else
    die "no SHA-256 tool on this runner (need sha256sum or shasum); refusing to install unverified"
  fi
}

resolve_latest() {
  local json tag_re='"tag_name"[[:space:]]*:[[:space:]]*"([^"]+)"'
  local headers=(-H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")
  if [ -n "${INPUT_TOKEN:-}" ]; then
    headers+=(-H "Authorization: Bearer ${INPUT_TOKEN}")
  fi
  json="$(mktemp)"
  fetch "$json" "https://api.github.com/repos/${REPO}/releases/latest" "${headers[@]}" \
    || die "could not resolve the latest gplay release from the GitHub API; pass a version such as 2.8.0"
  if [[ "$(tr -d '\n' <"$json")" =~ $tag_re ]]; then
    rm -f "$json"
    printf '%s\n' "${BASH_REMATCH[1]}"
  else
    rm -f "$json"
    die "the latest gplay release has no tag_name"
  fi
}

cmd_resolve() {
  local os arch requested ext
  case "$RUNNER_OS" in
    Linux) os=linux ;;
    macOS) os=darwin ;;
    Windows) os=windows ;;
    *) die "unsupported runner OS: $RUNNER_OS" ;;
  esac
  case "$RUNNER_ARCH" in
    X64) arch=amd64 ;;
    ARM64) arch=arm64 ;;
    *) die "unsupported runner architecture: $RUNNER_ARCH (gplay ships amd64 and arm64)" ;;
  esac

  requested="${INPUT_VERSION:-latest}"
  if [ "$requested" = "latest" ]; then
    requested="$(resolve_latest)"
  fi
  [[ "$requested" =~ $VERSION_RE ]] || die "invalid version '$requested': expected latest, 2.8.0 or v2.8.0"
  local version="${BASH_REMATCH[1]}"

  ext=tar.gz
  [ "$os" = windows ] && ext=zip

  {
    echo "version=$version"
    echo "tag=v$version"
    echo "archive=gplay_${version}_${os}_${arch}.${ext}"
    echo "key=setup-gplay-v${version}-${os}-${arch}"
  } >>"$GITHUB_OUTPUT"
  echo "Resolved gplay $version for $os/$arch"
}

cmd_install() {
  local base="https://github.com/${REPO}/releases/download/${TAG}"
  local cache_dir install_dir expected entries actual bin

  cache_dir="$(unix_path "$CACHE_PATH")"
  WORK="$(mktemp -d)"
  trap 'rm -rf "$WORK"' EXIT

  fetch "$WORK/checksums.txt" "$base/checksums.txt" \
    || die "could not download checksums.txt for $TAG (is it a published gplay release?); refusing to install unverified"

  if [ "$CACHE_HIT" = "true" ] && [ -f "$cache_dir/$ARCHIVE" ]; then
    echo "Using $ARCHIVE restored from the cache"
    cp "$cache_dir/$ARCHIVE" "$WORK/$ARCHIVE"
  else
    echo "Downloading $base/$ARCHIVE"
    fetch "$WORK/$ARCHIVE" "$base/$ARCHIVE" \
      || die "could not download $ARCHIVE; is gplay $TAG published for this platform?"
  fi

  expected="$(tr -d '\r' <"$WORK/checksums.txt" \
    | awk -v a="$ARCHIVE" '$2 == a || $2 == "*" a { print tolower($1) }')"
  entries="$(printf '%s' "$expected" | grep -c . || true)"
  [ "$entries" = "1" ] || die "expected one checksum for $ARCHIVE in checksums.txt, found $entries; refusing to install"
  actual="$(sha256 "$WORK/$ARCHIVE")"
  [ "$expected" = "$actual" ] || die "checksum mismatch for $ARCHIVE: expected $expected, got $actual"
  echo "Checksum verified: $actual"

  if [ "$CACHE_ENABLED" = "true" ] && [ "$CACHE_HIT" != "true" ]; then
    mkdir -p "$cache_dir"
    cp "$WORK/$ARCHIVE" "$cache_dir/$ARCHIVE"
  fi

  bin=gplay
  mkdir -p "$WORK/x"
  if [[ "$ARCHIVE" == *.zip ]]; then
    bin=gplay.exe
    command -v unzip >/dev/null 2>&1 || die "unzip is required to extract $ARCHIVE"
    unzip -q -o "$WORK/$ARCHIVE" "$bin" -d "$WORK/x"
  else
    tar -xzf "$WORK/$ARCHIVE" -C "$WORK/x" "$bin"
  fi

  install_dir="$(unix_path "$RUNNER_TEMP")/setup-gplay/$TAG/bin"
  mkdir -p "$install_dir"
  mv -f "$WORK/x/$bin" "$install_dir/$bin"
  chmod 0755 "$install_dir/$bin"

  native_path "$install_dir" >>"$GITHUB_PATH"
  echo "path=$(native_path "$install_dir/$bin")" >>"$GITHUB_OUTPUT"
  echo "Installed gplay $TAG at $install_dir/$bin"
}

case "${1:-}" in
  resolve) cmd_resolve ;;
  install) cmd_install ;;
  *) die "usage: setup-gplay.sh resolve|install" ;;
esac
