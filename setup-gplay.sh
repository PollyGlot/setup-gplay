#!/usr/bin/env bash
set -euo pipefail

readonly REPO="PollyGlot/google-play-cli"
readonly VERSION_RE='^v?([0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?)$'
readonly SALT_RE='^[0-9A-Za-z._-]*$'

escape_data() {
  local msg=$* pct='%' cr=$'\r' lf=$'\n'
  msg=${msg//$pct/%25}
  msg=${msg//$cr/%0D}
  msg=${msg//$lf/%0A}
  printf '%s\n' "$msg"
}

die() {
  echo "::error title=setup-gplay::$(escape_data "$*")" >&2
  exit 1
}

warn() {
  echo "::warning title=setup-gplay::$(escape_data "$*")" >&2
}

fetch() {
  local out="$1" url="$2"
  shift 2
  curl -q --fail --silent --show-error --location \
    --proto '=https' --proto-redir '=https' --tlsv1.2 \
    --retry 3 --retry-max-time 300 --connect-timeout 20 --max-time 300 \
    "$@" -o "$out" "$url"
}

auth_config() {
  local token=${INPUT_TOKEN//\\/\\\\}
  token=${token//\"/\\\"}
  printf 'header = "Authorization: Bearer %s"\n' "$token"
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
    sha256sum <"$1" | awk '{print tolower($1)}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 <"$1" | awk '{print tolower($1)}'
  else
    die "no SHA-256 tool on this runner (need sha256sum or shasum); refusing to install unverified"
  fi
}

resolve_latest() {
  local json tag_re='"tag_name"[[:space:]]*:[[:space:]]*"([^"]+)"'
  local url="https://api.github.com/repos/${REPO}/releases/latest"
  local headers=(-H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")
  json="$(mktemp)"
  if [ -n "${INPUT_TOKEN:-}" ]; then
    case "$INPUT_TOKEN" in
      *$'\n'* | *$'\r'*) die "the token input contains a line break" ;;
    esac
    auth_config | fetch "$json" "$url" "${headers[@]}" --config - \
      || die "could not resolve the latest gplay release from the GitHub API; pass a version such as 2.8.0"
  else
    fetch "$json" "$url" "${headers[@]}" \
      || die "could not resolve the latest gplay release from the GitHub API; pass a version such as 2.8.0"
  fi
  if [[ "$(tr -d '\n' <"$json")" =~ $tag_re ]]; then
    rm -f "$json"
    printf '%s\n' "${BASH_REMATCH[1]}"
  else
    rm -f "$json"
    die "the latest gplay release has no tag_name"
  fi
}

cmd_resolve() {
  local os arch requested ext cache salt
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

  cache="$(printf '%s' "${INPUT_CACHE-true}" | tr '[:upper:]' '[:lower:]')"
  case "$cache" in
    true | false) ;;
    *) die "invalid cache '${INPUT_CACHE:-}': expected true or false" ;;
  esac

  salt="${SETUP_GPLAY_TEST_CACHE_SALT:-}"
  [[ "$salt" =~ $SALT_RE ]] || die "invalid SETUP_GPLAY_TEST_CACHE_SALT '$salt': expected letters, digits, '.', '_' or '-'"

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
    echo "key=setup-gplay-v${version}-${os}-${arch}${salt:+-$salt}"
    echo "cache=$cache"
  } >>"$GITHUB_OUTPUT"
  echo "Resolved gplay $version for $os/$arch"
}

download_archive() {
  echo "Downloading $1/$ARCHIVE"
  fetch "$WORK/$ARCHIVE" "$1/$ARCHIVE" \
    || die "could not download $ARCHIVE; is gplay $TAG published for this platform?"
}

cmd_install() {
  local base="https://github.com/${REPO}/releases/download/${TAG}"
  local cache_dir install_dir expected entries actual bin from_cache=false

  cache_dir="$(unix_path "$CACHE_PATH")"
  WORK="$(mktemp -d)"
  trap 'rm -rf "$WORK"' EXIT

  fetch "$WORK/checksums.txt" "$base/checksums.txt" \
    || die "could not download checksums.txt for $TAG (is it a published gplay release?); refusing to install unverified"

  if [ "$CACHE_HIT" = "true" ] && [ -f "$cache_dir/$ARCHIVE" ]; then
    echo "Using $ARCHIVE restored from the cache"
    cp "$cache_dir/$ARCHIVE" "$WORK/$ARCHIVE"
    from_cache=true
  else
    download_archive "$base"
  fi

  expected="$(tr -d '\r' <"$WORK/checksums.txt" \
    | awk -v a="$ARCHIVE" '$2 == a || $2 == "*" a { print tolower($1) }')"
  entries="$(printf '%s' "$expected" | grep -c . || true)"
  [ "$entries" = "1" ] || die "expected one checksum for $ARCHIVE in checksums.txt, found $entries; refusing to install"
  actual="$(sha256 "$WORK/$ARCHIVE")"
  if [ "$expected" != "$actual" ] && [ "$from_cache" = "true" ]; then
    warn "the $ARCHIVE restored from cache key $CACHE_KEY does not match checksums.txt (expected $expected, got $actual); discarding it and downloading a fresh copy. Delete that cache key to stop re-downloading on every run."
    rm -f "$cache_dir/$ARCHIVE" "$WORK/$ARCHIVE"
    from_cache=false
    download_archive "$base"
    actual="$(sha256 "$WORK/$ARCHIVE")"
  fi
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
  if [ ! -f "$WORK/x/$bin" ] || [ -L "$WORK/x/$bin" ]; then
    die "$bin in $ARCHIVE is not a regular file; refusing to install"
  fi

  install_dir="$(unix_path "$RUNNER_TEMP")/setup-gplay/$TAG/bin"
  mkdir -p "$install_dir"
  mv -f "$WORK/x/$bin" "$install_dir/$bin"
  chmod 0755 "$install_dir/$bin"

  native_path "$install_dir" >>"$GITHUB_PATH"
  {
    echo "path=$(native_path "$install_dir/$bin")"
    echo "cache-hit=$from_cache"
  } >>"$GITHUB_OUTPUT"
  echo "Installed gplay $TAG at $install_dir/$bin"
}

case "${1:-}" in
  resolve) cmd_resolve ;;
  install) cmd_install ;;
  *) die "usage: setup-gplay.sh resolve|install" ;;
esac
