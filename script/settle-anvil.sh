#!/usr/bin/env bash
# Mine to the exact slot and settle the pending Anvil commit. Prints C5 fee growth.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

RPC="${ANVIL_RPC_URL:-http://127.0.0.1:8545}"
PK="${ANVIL_PRIVATE_KEY:-0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80}"
JSON="${1:-deployments/31337.json}"

if ! cast chain-id --rpc-url "$RPC" >/dev/null 2>&1; then
  echo "Anvil is not running at $RPC"
  exit 1
fi

if [ ! -f "$JSON" ]; then
  echo "missing $JSON — run ./script/deploy-anvil.sh first"
  exit 1
fi

eval "$(python3 - "$JSON" <<'PY'
import json, sys
d = json.loads(open(sys.argv[1]).read())
print(f"HOOK={d['hook']}")
print(f"PM={d['poolManager']}")
print(f"POOL={d['poolId']}")
PY
)"

ID="${COMMIT_ID:-}"
if [ -z "$ID" ]; then
  ID="$(cast logs --from-block 0 --to-block latest --rpc-url "$RPC" \
    --address "$HOOK" \
    'Committed(bytes32 indexed id,bytes32 indexed poolId,address indexed beneficiary,uint256 amountIn,uint256 targetBlock)' \
    | python3 -c "
import sys, re
text = sys.stdin.read()
ids = re.findall(r'0x[0-9a-fA-F]{64}', text)
print(ids[0] if ids else '')
")"
fi

if [ -z "$ID" ] || [ "${#ID}" -ne 66 ]; then
  echo "No commit id. Pass COMMIT_ID=0x..."
  exit 1
fi

echo "commit $ID"
echo "block  $(cast block-number --rpc-url "$RPC")"
STATUS="$(cast call "$HOOK" 'statusOf(bytes32)(uint8)' "$ID" --rpc-url "$RPC")"
echo "status $STATUS"
if [ "$STATUS" != "1" ]; then
  echo "commit is not Pending (1=Pending, 2=Settled, 3=Cancelled)"
  exit 1
fi

TARGET="$(cast call "$HOOK" 'targetBlock(bytes32)(uint256)' "$ID" --rpc-url "$RPC")"
echo "target $TARGET"

echo "=== feeGrowth BEFORE ==="
forge script script/ReadFeeGrowth.s.sol:ReadFeeGrowth \
  --sig "run(address,bytes32)" "$PM" "$POOL" \
  --rpc-url "$RPC"

NOW="$(cast block-number --rpc-url "$RPC")"
NEED=$((TARGET + 1))
while [ "$NOW" -lt "$NEED" ]; do
  cast rpc anvil_mine --rpc-url "$RPC" >/dev/null
  NOW="$(cast block-number --rpc-url "$RPC")"
done

SLOT="$(cast call "$HOOK" 'executionSlot(bytes32)(uint256)' "$ID" --rpc-url "$RPC")"
echo "slot   $SLOT"
NOW="$(cast block-number --rpc-url "$RPC")"
# Automine puts the settle tx in now+1. Sit on slot-1 so the send lands on slot.
if [ "$NOW" -ge "$SLOT" ]; then
  echo "missed slot (now=$NOW slot=$SLOT). This commit can only cancel."
  exit 1
fi
while [ "$NOW" -lt $((SLOT - 1)) ]; do
  cast rpc anvil_mine --rpc-url "$RPC" >/dev/null
  NOW="$(cast block-number --rpc-url "$RPC")"
done

echo "sending settle from block $NOW (will land in $((NOW + 1)), need $SLOT)"
cast send "$HOOK" "settle(bytes32)" "$ID" --rpc-url "$RPC" --private-key "$PK"

echo "=== feeGrowth AFTER ==="
forge script script/ReadFeeGrowth.s.sol:ReadFeeGrowth \
  --sig "run(address,bytes32)" "$PM" "$POOL" \
  --rpc-url "$RPC"

echo "status $(cast call "$HOOK" 'statusOf(bytes32)(uint8)' "$ID" --rpc-url "$RPC")  (2=Settled)"
echo "C5: feeGrowthGlobal must be strictly larger on the donated currency."
