#!/usr/bin/env bash
# Fresh Anvil C5: deploy, absorb one commit, settle on the exact slot, print fee growth.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

RPC="${ANVIL_RPC_URL:-http://127.0.0.1:8545}"
PK="${ANVIL_PRIVATE_KEY:-0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80}"
WHO=0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266

./script/deploy-anvil.sh

eval "$(python3 - deployments/31337.json <<'PY'
import json
d = json.loads(open("deployments/31337.json").read())
print(f"HOOK={d['hook']}")
print(f"PM={d['poolManager']}")
print(f"POOL={d['poolId']}")
print(f"SWAP={d['swapRouter']}")
print(f"T0={d['token0']}")
print(f"T1={d['token1']}")
PY
)"

DATA=$(cast abi-encode "f(address)" "$WHO")
echo "=== absorb 80 ether ==="
cast send "$SWAP" \
  "swap((address,address,uint24,int24,address),(bool,int256,uint160),(bool,bool),bytes)" \
  "($T0,$T1,500,10,$HOOK)" \
  "(true,-80000000000000000000,4295128740)" \
  "(false,false)" \
  "$DATA" \
  --rpc-url "$RPC" --private-key "$PK" --gas-limit 800000

ID="$(cast logs --from-block 0 --to-block latest --rpc-url "$RPC" \
  --address "$HOOK" \
  'Committed(bytes32 indexed id,bytes32 indexed poolId,address indexed beneficiary,uint256 amountIn,uint256 targetBlock)' \
  | python3 -c "
import sys, re
text = sys.stdin.read()
# Committed(bytes32,bytes32,address,uint256,uint256) — topics[1] is id.
topic0 = "0x5169f1fae85f2c0e87c68fcc93eb8b403f9736568ddcfd4c7c136033b3699257"
ids = re.findall(r"0x[0-9a-fA-F]{64}", text)
if topic0 in ids:
    i = ids.index(topic0)
    print(ids[i+1] if i+1 < len(ids) else "")
else:
    print(ids[1] if len(ids) > 1 else (ids[0] if ids else ""))
")"
if [ "${#ID}" -ne 66 ]; then
  echo "gate did not absorb — no Committed log"
  exit 1
fi

COMMIT_ID="$ID" ./script/settle-anvil.sh
