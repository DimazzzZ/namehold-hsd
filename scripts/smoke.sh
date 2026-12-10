#!/usr/bin/env bash
# Smoke-test a built bundle the way the wallet will run it (R3 of the wallet's
# docs/specs/2026-12-08-bundled-hsd.md):
#
#   scripts/smoke.sh dist/namehold-hsd-<bundle id>-<target>.tar.gz [hsd version]
#
# - unpack into a fresh folder (on macOS, mark every file quarantined, as a
#   browser download would be) and check every file against manifest.json;
# - run hsd with a PATH that holds nothing (no compiler, Python or Node);
# - `--version` prints the pinned hsd version;
# - a regtest full node started with the wallet's arguments (key in
#   HSD_API_KEY, --no-auth=false, both indexes) answers 401 without the key and
#   its info with it, lists the wallet `primary`, and mines five blocks;
# - an SPV node peered only with it says it is SPV and reaches five headers.
set -euo pipefail

ARCHIVE="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/versions.env"
WANT_HSD="${2:-$HSD_VERSION}"

DIR="$(mktemp -d)"
FULL_PID=""; SPV_PID=""
trap 'kill $FULL_PID $SPV_PID 2>/dev/null || true' EXIT

mkdir "$DIR/bundle" "$DIR/empty-path"
tar -xzf "$ARCHIVE" -C "$DIR/bundle"
B="$DIR/bundle"

if [ "$(uname -s)" = Darwin ]; then
  Q="0081;$(printf %x "$(date +%s)");Safari;$(uuidgen)"
  find "$B" -type f -exec xattr -w com.apple.quarantine "$Q" {} \;
fi

if [ -f "$B/node.exe" ]; then NODE="$B/node.exe"; else NODE="$B/node"; fi
HSD="$B/node_modules/hsd/bin/hsd"
[ -f "$NODE" ] && [ -f "$HSD" ] || { echo "bundle layout: want node and node_modules/hsd/bin/hsd at the root" >&2; exit 1; }

# Every run of the bundle's node sees an empty PATH.
bnode() { PATH="$DIR/empty-path" "$NODE" "$@"; }

bnode "$ROOT/scripts/manifest.js" check "$B"

VERSION="$(bnode "$HSD" --version)"
[ "$VERSION" = "$WANT_HSD" ] || { echo "hsd --version printed '$VERSION', want $WANT_HSD" >&2; exit 1; }
echo "hsd --version: $VERSION"

KEY="smoke-$RANDOM$RANDOM$RANDOM"
# code PORT [curl args...]: the HTTP status of GET /
code() { local port=$1; shift; curl -s -m 10 -o /dev/null -w '%{http_code}' "$@" "http://127.0.0.1:$port/"; }
get() { curl -fsS -m 10 -u "x:$KEY" "http://127.0.0.1:$1$2"; }
rpc() { curl -fsS -m 10 -u "x:$KEY" -X POST "http://127.0.0.1:$1/" -d "$2"; }
# json EXPR: evaluate a property path such as .chain.height on stdin's JSON
json() { bnode -e "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>{let v=JSON.parse(s);if(v&&v.error)throw new Error(JSON.stringify(v.error));for(const k of process.argv[1].split('.').filter(Boolean))v=v[k];console.log(typeof v==='object'?JSON.stringify(v):v)})" "$1"; }
wait_up() {
  for _ in $(seq 1 90); do [ "$(code "$1")" = 401 ] && return 0; sleep 1; done
  echo "node on port $1 never answered" >&2; return 1
}

# The wallet's arguments (hsd_command), on spare ports.
start_hsd() {
  local name=$1; shift
  HSD_API_KEY="$KEY" PATH="$DIR/empty-path" "$NODE" "$HSD" \
    --prefix="$DIR/data-$name" --no-auth=false --http-host=127.0.0.1 \
    --network=regtest --log-level=info "$@" > "$DIR/$name.log" 2>&1 &
}

start_hsd full --index-address --index-tx \
  --http-port=44037 --port=44038 --ns-port=44049 --rs-port=44050 --wallet-http-port=44039 \
  --bip37 --listen --host=127.0.0.1
FULL_PID=$!
wait_up 44037 || { tail -30 "$DIR/full.log"; exit 1; }

[ "$(code 44037)" = 401 ] || { echo "full node answered without the key" >&2; exit 1; }
[ "$(code 44037 -u "x:wrong")" = 401 ] || { echo "full node took a wrong key" >&2; exit 1; }
[ "$(get 44037 / | json .chain.options.spv)" = false ] || { echo "full node says it is SPV" >&2; exit 1; }
echo "full node: 401 without the key, info with it"

WALLETS="$(get 44039 /wallet)"
[ "$(printf '%s' "$WALLETS" | json .0)" = primary ] || { echo "wallet plugin lists $WALLETS, want primary" >&2; exit 1; }
echo "wallet plugin: primary"

ADDR="$(rpc 44039 '{"method":"getnewaddress"}' | json .result)"
rpc 44037 "{\"method\":\"generatetoaddress\",\"params\":[5,\"$ADDR\"]}" >/dev/null
[ "$(get 44037 / | json .chain.height)" = 5 ] || { echo "full node did not reach 5 blocks" >&2; exit 1; }
echo "full node: 5 blocks"

start_hsd spv --spv \
  --http-port=45037 --port=45038 --ns-port=45049 --rs-port=45050 --wallet-http-port=45039 \
  --only=127.0.0.1:44038
SPV_PID=$!
wait_up 45037 || { tail -30 "$DIR/spv.log"; exit 1; }
[ "$(get 45037 / | json .chain.options.spv)" = true ] || { echo "spv node does not say it is SPV" >&2; exit 1; }

HEIGHT=""
for _ in $(seq 1 60); do
  HEIGHT="$(get 45037 / | json .chain.height)"
  [ "$HEIGHT" = 5 ] && break
  sleep 1
done
[ "$HEIGHT" = 5 ] || { echo "spv node at height $HEIGHT, want 5" >&2; tail -30 "$DIR/spv.log"; exit 1; }
echo "spv node: SPV, 5 headers"

kill "$SPV_PID" "$FULL_PID"
wait "$SPV_PID" "$FULL_PID" 2>/dev/null || true
FULL_PID=""; SPV_PID=""
echo "smoke OK"
