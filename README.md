# namehold-hsd

Builds [hsd](https://github.com/handshake-org/hsd), the Handshake full node, together with a trimmed official Node.js runtime into one self-contained archive per platform. The [Namehold wallet](https://github.com/DimazzzZ/namehold-wallet) downloads this archive when the user asks it to run a node, checks it against a SHA-256 pinned inside the wallet, and starts hsd from it. People who run their own hsd don't need it.

Status: prototype. CI builds and smoke-tests every target; nothing is released yet.

## Targets

| Target | Runner |
| --- | --- |
| `darwin-arm64` | `macos-latest` |
| `darwin-x64` | `macos-15-intel` |
| `linux-x64` | `ubuntu-22.04` |
| `win-x64` | `windows-latest` |

## What is inside

- `node/`: the official Node.js runtime from nodejs.org (version in `versions.env`), checked against the release's `SHASUMS256.txt`, with npm and headers removed.
- `hsd/node_modules/`: hsd and its production dependencies from `package-lock.json`, native addons (`bcrypto`, `bdb`, `goosig`) compiled on the target's runner.
- `LICENSES/`: the Node.js and hsd licence texts.
- `manifest.json`: target, versions and the command that starts hsd.

The optional `unbound` addon is left out. Without a system `libunbound` it builds with unresolved symbols and crashes when the node opens; hsd then uses its JavaScript recursive resolver instead.

## Build locally

```sh
./scripts/build.sh darwin-arm64        # the target must match your machine
./scripts/smoke.sh dist/namehold-hsd-8.0.0-darwin-arm64.tar.gz
```

The smoke test unpacks the archive into a fresh directory (on macOS it marks every file quarantined first), starts a regtest full node and an SPV node that syncs from it, mines five blocks, and checks both nodes see them.

## Licence

The build scripts are MIT. The archives contain Node.js and hsd under their own licences, both MIT.
