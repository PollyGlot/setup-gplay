# setup-gplay

GitHub Action that installs [gplay](https://github.com/PollyGlot/google-play-cli), the Google Play Developer API CLI, at the version you choose (`latest` by default). The release archive is checked against the release's `checksums.txt` before anything lands on `PATH`, and the verified archive is cached between runs.

Runs on Linux, macOS and Windows runners, x64 and arm64.

## Usage

```yaml
steps:
  - uses: PollyGlot/setup-gplay@v1
    with:
      version: 2.8.0
  - run: gplay version
```

Pin `version` in CI so a new gplay release never changes a build on its own. `latest` is the default and resolves the newest release through the GitHub API on every run.

`@v1` follows every compatible `v1.x` release of the Action; `@v1.0.0` pins one exact release. Releases are listed on the [releases page](https://github.com/PollyGlot/setup-gplay/releases).

For a supply-chain-hardened workflow, pin the Action itself to a full commit SHA instead of `@v1`:

```yaml
  - uses: PollyGlot/setup-gplay@<commit-sha> # v1
```

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| `version` | `latest` | gplay version to install: `latest`, `2.8.0` or `v2.8.0`. |
| `cache` | `true` | Cache the verified release archive across runs: `true` or `false`, in any case; empty means `true`. Any other value fails the step. |
| `token` | `github.token` on github.com, empty elsewhere | Token for the GitHub API call that resolves `latest`, to avoid the anonymous rate limit. Only used when `version` is `latest`. |

## Outputs

| Output | Description |
| --- | --- |
| `version` | Installed version, without the leading `v` (for example `2.8.0`). |
| `path` | Absolute path to the installed `gplay` binary (`gplay.exe` on Windows). |
| `cache-hit` | `true` when the installed archive came from the cache. `false` when it was downloaded, including when a restored archive failed verification and was replaced by a fresh download. |

```yaml
  - id: gplay
    uses: PollyGlot/setup-gplay@v1
    with:
      version: 2.8.0
  - run: echo "gplay ${{ steps.gplay.outputs.version }} at ${{ steps.gplay.outputs.path }}"
```

## How it works

1. Resolves the version (`latest` through `GET /repos/PollyGlot/google-play-cli/releases/latest`) and maps the runner to the release asset: `gplay_<version>_<linux|darwin|windows>_<amd64|arm64>`, `.tar.gz` on Linux and macOS, `.zip` on Windows.
2. Restores the archive from the Actions cache, keyed by version, OS and architecture.
3. Downloads `checksums.txt` from the release on every run, downloads the archive on a cache miss, and compares its SHA-256 with the single matching entry. If an archive restored from the cache does not match, the step logs a warning naming the cache key, discards that archive and downloads a fresh one. A mismatch on a downloaded archive, a missing entry or a download error fails the step.
4. Extracts only the `gplay` binary, which must be a regular file, into `$RUNNER_TEMP/setup-gplay/<tag>/bin` and adds that directory to `PATH`.
5. On a cache miss, saves the verified archive to the cache.

## Security notes

- Nothing is extracted or added to `PATH` until the checksum matches. A failed verification leaves no binary behind.
- Only verified archives are written to the cache, and a cached archive is verified again against a freshly downloaded `checksums.txt` on every run. A cache entry that no longer matches (republished asset, truncated entry) is never installed: the step warns, downloads the archive again and verifies that copy. Cache entries cannot be overwritten, so the warning repeats on every run until you delete the key it names (`gh cache delete <key>`).
- The checksum proves the archive matches what the release published. It does not prove who published the release: `checksums.txt` and the archive come from the same GitHub release. Verifying the release's Sigstore bundle (`checksums.txt.sigstore.json`) is planned as a follow-up.
- All downloads use HTTPS only, redirects included, ignore any `.curlrc` on the runner, and give up within 10 minutes: each attempt is capped at 5 minutes and no retry starts after the first 5.
- The `token` input is sent only to `api.github.com`, and only to resolve `latest`. It reaches curl through stdin, never its command line, so it does not show in the process list. It does stay in the environment of the step that resolves the version, like any input passed to a step. On GitHub Enterprise Server the default is empty, so the instance token never leaves the instance.
- Third-party actions used inside this Action are pinned by full commit SHA.

## License

MIT
