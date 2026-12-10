#!/usr/bin/env bash
# Build the hsd bundle for one target.
#
#   scripts/build.sh <target> [build number]
#
# target: darwin-arm64 | darwin-x64 | linux-x64 | win-x64 (must match the
# runner: native addons are compiled for the machine that runs this).
# build number: the second half of the bundle id `<hsd>-<build>` (default 0,
# which marks a bundle that was never released).
#
# Output: dist/namehold-hsd-<bundle id>-<target>.tar.gz and its .sha256.
# Layout inside the archive, the one the wallet runs (bundle_script and
# bundle_node in its src-tauri/src/commands/node.rs):
#   node | node.exe        the official Node.js executable, unmodified
#   node_modules/hsd/...   hsd and its production dependencies, pruned
#   LICENSE.node           Node.js's licence (each package keeps its own)
#   manifest.json          ids, versions and every other file's SHA-256
set -euo pipefail

TARGET="${1:?usage: build.sh <target> [build number]}"
BUILD="${2:-0}"
case "$BUILD" in ''|*[!0-9]*) echo "build number must be digits: $BUILD" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/versions.env"
BUNDLE_ID="$HSD_VERSION-$BUILD"

case "$TARGET" in
  darwin-arm64|darwin-x64|linux-x64) NODE_PKG="node-$NODE_VERSION-$TARGET"; NODE_EXT=tar.gz; NODE_NAME=node ;;
  win-x64) NODE_PKG="node-$NODE_VERSION-win-x64"; NODE_EXT=zip; NODE_NAME=node.exe ;;
  *) echo "unknown target: $TARGET" >&2; exit 2 ;;
esac

sha256() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

WORK="$ROOT/build/$TARGET"
STAGE="$WORK/stage"
rm -rf "$WORK"
mkdir -p "$WORK" "$STAGE" "$ROOT/dist"

# 1. Official Node.js runtime, verified against the release's SHASUMS256.txt.
cd "$WORK"
curl -fsSLO "https://nodejs.org/dist/$NODE_VERSION/$NODE_PKG.$NODE_EXT"
curl -fsSLO "https://nodejs.org/dist/$NODE_VERSION/SHASUMS256.txt"
EXPECTED="$(grep " $NODE_PKG.$NODE_EXT\$" SHASUMS256.txt | cut -d' ' -f1)"
[ -n "$EXPECTED" ] || { echo "no checksum for $NODE_PKG.$NODE_EXT" >&2; exit 1; }
[ "$EXPECTED" = "$(sha256 "$NODE_PKG.$NODE_EXT")" ] || { echo "node checksum mismatch" >&2; exit 1; }

if [ "$NODE_EXT" = zip ]; then
  # Git Bash on the Windows runners has no unzip; 7-Zip is preinstalled.
  if command -v unzip >/dev/null; then unzip -q "$NODE_PKG.zip"; else 7z x -bd -y "$NODE_PKG.zip" >/dev/null; fi
  NODE_BIN="$WORK/$NODE_PKG/node.exe"
  NPM_CLI="$WORK/$NODE_PKG/node_modules/npm/bin/npm-cli.js"
else
  tar -xzf "$NODE_PKG.tar.gz"
  NODE_BIN="$WORK/$NODE_PKG/bin/node"
  NPM_CLI="$WORK/$NODE_PKG/lib/node_modules/npm/bin/npm-cli.js"
fi

# 2. hsd from the pinned lockfile, built by this very Node so the addons match
#    its ABI. `unbound` (optional, via bns) is left out on purpose: without a
#    system libunbound it builds with unresolved symbols and segfaults when the
#    node opens; bns then falls back to its JS recursive resolver.
cp "$ROOT/package.json" "$ROOT/package-lock.json" "$STAGE/"
cd "$STAGE"
PATH="$(dirname "$NODE_BIN"):$PATH" "$NODE_BIN" "$NPM_CLI" ci \
  --omit=dev --omit=optional --no-audit --no-fund --foreground-scripts
rm -f package.json package-lock.json node_modules/.package-lock.json
# Launcher links and shims: the wallet runs node_modules/hsd/bin/hsd directly.
rm -rf node_modules/.bin

ADDONS="bcrypto/build/Release/bcrypto.node bdb/build/Release/leveldown.node goosig/build/Release/goosig.node"
for addon in $ADDONS; do
  [ -f "node_modules/$addon" ] || { echo "missing native addon: $addon" >&2; exit 1; }
done
[ ! -e node_modules/unbound ] || { echo "unbound must not be bundled" >&2; exit 1; }

# 3. Prune what only the build or a reader needs. Native packages keep their
#    compiled addon (build/Release/*.node) and lose sources and intermediates;
#    every package keeps its licence file.
for pkg in bcrypto bdb goosig; do
  dir="node_modules/$pkg"
  find "$dir/build" -mindepth 1 -maxdepth 1 ! -name Release -exec rm -rf {} +
  find "$dir/build/Release" -mindepth 1 ! -name '*.node' -exec rm -rf {} +
  rm -rf "$dir/src" "$dir/deps" "$dir/include" "$dir/binding.gyp"
done
find node_modules -type d \( -name test -o -name tests -o -name bench -o -name benchmark \
  -o -name docs -o -name example -o -name examples -o -name .github \) -prune -exec rm -rf {} +
find node_modules -type f \( -name '*.md' -o -name '*.markdown' -o -name '*.c' -o -name '*.cc' \
  -o -name '*.h' -o -name '*.gyp' -o -name '*.gypi' -o -name '*.map' -o -name '*.ts' \) \
  ! -iname 'license*' ! -iname 'licence*' -delete
for addon in $ADDONS; do
  [ -f "node_modules/$addon" ] || { echo "pruning removed $addon" >&2; exit 1; }
done

# 4. The runtime: only the executable, unmodified, beside node_modules.
cp "$NODE_BIN" "$STAGE/$NODE_NAME"
cp "$WORK/$NODE_PKG/LICENSE" "$STAGE/LICENSE.node"

# 5. manifest.json: every file but itself, with its SHA-256 (R1). Written by
#    the bundled node so it works the same on every runner.
"$NODE_BIN" "$ROOT/scripts/manifest.js" write "$STAGE" \
  "$BUNDLE_ID" "$TARGET" "$NODE_VERSION" "$HSD_VERSION" "$NODE_NAME"

# 6. Archive + checksum.
NAME="namehold-hsd-$BUNDLE_ID-$TARGET.tar.gz"
tar -czf "$ROOT/dist/$NAME" -C "$STAGE" .
cd "$ROOT/dist"
echo "$(sha256 "$NAME")  $NAME" > "$NAME.sha256"
cat "$NAME.sha256"
du -h "$NAME"
