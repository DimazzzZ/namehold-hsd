#!/usr/bin/env bash
# Build the hsd bundle for one target.
#
#   scripts/build.sh <target>
#
# target: darwin-arm64 | darwin-x64 | linux-x64 | win-x64 (must match the
# runner: native addons are compiled for the machine that runs this).
#
# Output: dist/namehold-hsd-<hsd>-<target>.tar.gz and its .sha256.
# Layout inside the archive:
#   node/            trimmed official Node.js runtime (no npm, no headers)
#   hsd/node_modules hsd and its production dependencies
#   LICENSES/        Node.js and hsd licence texts
#   manifest.json    versions and target
set -euo pipefail

TARGET="${1:?usage: build.sh <target>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/versions.env"

case "$TARGET" in
  darwin-arm64|darwin-x64|linux-x64) NODE_PKG="node-$NODE_VERSION-$TARGET"; NODE_EXT=tar.gz ;;
  win-x64) NODE_PKG="node-$NODE_VERSION-win-x64"; NODE_EXT=zip ;;
  *) echo "unknown target: $TARGET" >&2; exit 2 ;;
esac

WORK="$ROOT/build/$TARGET"
STAGE="$WORK/stage"
rm -rf "$WORK"
mkdir -p "$WORK" "$STAGE/hsd" "$STAGE/LICENSES" "$ROOT/dist"

# 1. Official Node.js runtime, verified against the release's SHASUMS256.txt.
cd "$WORK"
curl -fsSLO "https://nodejs.org/dist/$NODE_VERSION/$NODE_PKG.$NODE_EXT"
curl -fsSLO "https://nodejs.org/dist/$NODE_VERSION/SHASUMS256.txt"
EXPECTED="$(grep " $NODE_PKG.$NODE_EXT\$" SHASUMS256.txt | cut -d' ' -f1)"
[ -n "$EXPECTED" ] || { echo "no checksum for $NODE_PKG.$NODE_EXT" >&2; exit 1; }
if command -v sha256sum >/dev/null; then
  ACTUAL="$(sha256sum "$NODE_PKG.$NODE_EXT" | cut -d' ' -f1)"
else
  ACTUAL="$(shasum -a 256 "$NODE_PKG.$NODE_EXT" | cut -d' ' -f1)"
fi
[ "$EXPECTED" = "$ACTUAL" ] || { echo "node checksum mismatch" >&2; exit 1; }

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
cp "$ROOT/package.json" "$ROOT/package-lock.json" "$STAGE/hsd/"
cd "$STAGE/hsd"
PATH="$(dirname "$NODE_BIN"):$PATH" "$NODE_BIN" "$NPM_CLI" ci \
  --omit=dev --omit=optional --no-audit --no-fund --foreground-scripts
rm -f package.json package-lock.json

for addon in bcrypto/build/Release/bcrypto.node \
             bdb/build/Release/leveldown.node \
             goosig/build/Release/goosig.node; do
  [ -f "node_modules/$addon" ] || { echo "missing native addon: $addon" >&2; exit 1; }
done
[ ! -e node_modules/unbound ] || { echo "unbound must not be bundled" >&2; exit 1; }

# 3. Trimmed runtime: the bundle only ever runs `node <hsd>`.
mkdir -p "$STAGE/node"
if [ "$NODE_EXT" = zip ]; then
  cp "$NODE_BIN" "$STAGE/node/node.exe"
else
  mkdir -p "$STAGE/node/bin"
  cp "$NODE_BIN" "$STAGE/node/bin/node"
fi
cp "$WORK/$NODE_PKG/LICENSE" "$STAGE/LICENSES/node.txt"
cp "$STAGE/hsd/node_modules/hsd/LICENSE" "$STAGE/LICENSES/hsd.txt"

cat > "$STAGE/manifest.json" <<EOF
{
  "target": "$TARGET",
  "node": "$NODE_VERSION",
  "hsd": "$HSD_VERSION",
  "entry": ["$( [ "$NODE_EXT" = zip ] && echo node/node.exe || echo node/bin/node )", "hsd/node_modules/hsd/bin/hsd"]
}
EOF

# 4. Archive + checksum.
OUT="$ROOT/dist/namehold-hsd-$HSD_VERSION-$TARGET.tar.gz"
tar -czf "$OUT" -C "$STAGE" .
cd "$ROOT/dist"
if command -v sha256sum >/dev/null; then
  sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256"
else
  shasum -a 256 "$(basename "$OUT")" > "$(basename "$OUT").sha256"
fi
cat "$(basename "$OUT").sha256"
du -h "$OUT"
