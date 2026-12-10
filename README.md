# namehold-hsd

Builds [hsd](https://github.com/handshake-org/hsd), the Handshake full node, together with a trimmed official Node.js runtime into one self-contained archive per platform. The [Namehold wallet](https://github.com/DimazzzZ/namehold-wallet) downloads this archive when the user asks it to run a node, checks it against a SHA-256 pinned inside the wallet, and starts hsd from it. People who run their own hsd don't need it.

Status: CI builds and smoke-tests every target; nothing is released yet.

## Targets

| Target | Runner |
| --- | --- |
| `darwin-arm64` | `macos-latest` |
| `darwin-x64` | `macos-15-intel` |
| `linux-x64` | `ubuntu-22.04` |
| `win-x64` | `windows-latest` |

## What is inside

One `namehold-hsd-<bundle id>-<target>.tar.gz` per target, the bundle id being `<hsd version>-<build number>`:

- `node` (`node.exe` on Windows): the official Node.js executable from nodejs.org (version in `versions.env`), checked against the release's `SHASUMS256.txt` and left unmodified.
- `node_modules/`: hsd and its production dependencies from `package-lock.json`, installed by that same `node` so the native addons (`bcrypto`, `bdb`, `goosig`) are compiled for it on the target's runner, then pruned of sources, build intermediates, tests and docs. Every package keeps its licence file.
- `LICENSE.node`: the Node.js licence.
- `manifest.json`: bundle id, target, versions, the command that starts hsd (`node node_modules/hsd/bin/hsd`) and every other file with its size and SHA-256.

The optional `unbound` addon is left out. Without a system `libunbound` it builds with unresolved symbols and crashes the process as the node opens; hsd then uses its JavaScript recursive resolver instead.

## Build locally

```sh
./scripts/build.sh darwin-arm64        # the target must match your machine; build number defaults to 0
./scripts/smoke.sh dist/namehold-hsd-8.0.0-0-darwin-arm64.tar.gz
```

The smoke test unpacks the archive into a fresh folder (on macOS it marks every file quarantined first), checks every file against `manifest.json`, and runs hsd with an empty `PATH`: `--version`, then a regtest full node started with the wallet's arguments that must refuse a request without its API key, list the wallet `primary` and mine five blocks, then an SPV node peered only with it that must say it is SPV and reach the same height.

## Releases

The `Release` workflow is run by hand with a build number. It builds and smoke-tests all four targets, and only when every one passed publishes them, with `SHA256SUMS` and a build provenance attestation, as the release `hsd-bundle-<hsd version>-<build>`. An existing tag is never rebuilt or replaced: a changed bundle takes a new build number. The wallet pins each archive's URL, size and SHA-256 in its code.

## Licence

The build scripts are MIT. The archives contain Node.js and hsd under their own licences, both MIT.
