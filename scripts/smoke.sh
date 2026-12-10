#!/usr/bin/env bash
# Smoke-test a built bundle: unpack it into a fresh directory, start a regtest
# full node (the way the wallet runs it) and an SPV node that syncs from it,
# mine 5 blocks, and check both see them.
#
#   scripts/smoke.sh dist/namehold-hsd-<hsd>-<target>.tar.gz
set -euo pipefail

ARCHIVE="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
DIR="$(mktemp -d)"
trap 'kill $FULL_PID $SPV_PID 2>/dev/null || true' EXIT
FULL_PID=""; SPV_PID=""

tar -xzf "$ARCHIVE" -C "$DIR"

# On macOS, mark everything quarantined, as a browser download would be.
if [ "$(uname -s)" = Darwin ]; then
  Q="0081;$(printf %x "$(date +%s)");Safari;$(uuidgen)"
  find "$DIR" -type f \( -perm -u+x -o -name '*.node' \) -exec xattr -w com.apple.quarantine "$Q" {} \;
fi

if [ -f "$DIR/node/node.exe" ]; then NODE="$DIR/node/node.exe"; else NODE="$DIR/node/bin/node"; fi
HSD="$DIR/hsd/node_modules/hsd/bin/hsd"
"$NODE" "$HSD" --version

rpc() { curl -fsS -m 10 -X POST "127.0.0.1:$1" -d "$2"; }
# field KEY: print result[KEY] of a JSON-RPC reply on stdin (no KEY: result).
field() { "$NODE" -e "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>{const r=JSON.parse(s);if(r.error)throw new Error(JSON.stringify(r.error));const k=process.argv[1];console.log(k?r.result[k]:r.result)})" "${1:-}"; }
wait_rpc() {
  for _ in $(seq 1 60); do rpc "$1" '{"method":"getblockchaininfo"}' >/dev/null 2>&1 && return 0; sleep 1; done
  echo "node on port $1 never answered" >&2; return 1
}

COMMON=(--network=regtest --no-auth --http-host=127.0.0.1)

"$NODE" "$HSD" "${COMMON[@]}" --prefix="$DIR/data-full" \
  --http-port=44037 --port=44038 --ns-port=44049 --rs-port=44050 --wallet-http-port=44039 \
  --index-tx --index-address --bip37 --listen --host=127.0.0.1 > "$DIR/full.log" 2>&1 &
FULL_PID=$!
wait_rpc 44037 || { tail -30 "$DIR/full.log"; exit 1; }

ADDR="$(rpc 44039 '{"method":"getnewaddress"}' | field)"
rpc 44037 "{\"method\":\"generatetoaddress\",\"params\":[5,\"$ADDR\"]}" >/dev/null
FULL_BLOCKS="$(rpc 44037 '{"method":"getblockchaininfo"}' | field blocks)"
[ "$FULL_BLOCKS" = 5 ] || { echo "full node at $FULL_BLOCKS blocks, want 5" >&2; exit 1; }
echo "full node: 5 blocks"

"$NODE" "$HSD" "${COMMON[@]}" --spv --prefix="$DIR/data-spv" \
  --http-port=45037 --port=45038 --ns-port=45049 --rs-port=45050 --wallet-http-port=45039 \
  --only=127.0.0.1:44038 > "$DIR/spv.log" 2>&1 &
SPV_PID=$!
wait_rpc 45037 || { tail -30 "$DIR/spv.log"; exit 1; }

for _ in $(seq 1 60); do
  SPV_HEADERS="$(rpc 45037 '{"method":"getblockchaininfo"}' | field headers)"
  [ "$SPV_HEADERS" = 5 ] && break
  sleep 1
done
[ "$SPV_HEADERS" = 5 ] || { echo "spv node at $SPV_HEADERS headers, want 5" >&2; tail -30 "$DIR/spv.log"; exit 1; }
echo "spv node: 5 headers"

kill "$SPV_PID" "$FULL_PID"
wait "$SPV_PID" "$FULL_PID" 2>/dev/null || true
FULL_PID=""; SPV_PID=""
echo "smoke OK"
