#!/usr/bin/env bash
# Start a local Anvil (if needed) and deploy the full Jitter stack.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

RPC="${ANVIL_RPC_URL:-http://127.0.0.1:8545}"
# Anvil account 0. Public, well-known, never use on a real network.
PK="${ANVIL_PRIVATE_KEY:-0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80}"
PORT="${ANVIL_PORT:-8545}"

if ! command -v anvil >/dev/null 2>&1; then
  echo "anvil not found. Install Foundry: https://book.getfoundry.sh/getting-started/installation"
  exit 1
fi

STARTED=0
if ! cast chain-id --rpc-url "$RPC" >/dev/null 2>&1; then
  echo "Starting anvil on :$PORT (Cancun, 100kb code size)..."
  anvil \
    --hardfork cancun \
    --code-size-limit 100000 \
    --host 127.0.0.1 \
    --port "$PORT" \
    > /tmp/jitter-anvil.log 2>&1 &
  echo $! > /tmp/jitter-anvil.pid
  STARTED=1
  for _ in $(seq 1 50); do
    if cast chain-id --rpc-url "$RPC" >/dev/null 2>&1; then
      break
    fi
    sleep 0.1
  done
  if ! cast chain-id --rpc-url "$RPC" >/dev/null 2>&1; then
    echo "anvil failed to start. See /tmp/jitter-anvil.log"
    exit 1
  fi
fi

CHAIN="$(cast chain-id --rpc-url "$RPC")"
if [ "$CHAIN" != "31337" ]; then
  echo "Expected chain id 31337 at $RPC, got $CHAIN"
  exit 1
fi

echo "Deploying Jitter to Anvil at $RPC"
# --slow: one tx per block so the EWMA warm-up actually advances lastBlock.
forge script script/DeployAnvil.s.sol:DeployAnvil \
  --rpc-url "$RPC" \
  --private-key "$PK" \
  --broadcast \
  --slow \
  -vv

if [ -f deployments/31337.json ]; then
  echo
  echo "Addresses written to deployments/31337.json"
  if command -v python3 >/dev/null 2>&1; then
    python3 - <<'PY'
import json
from pathlib import Path
d = json.loads(Path("deployments/31337.json").read_text())
for k in ("hook", "entropy", "poolManager", "swapRouter", "token0", "token1", "poolId"):
    if k in d:
        print(f"  {k:24} {d[k]}")
print()
print("cast example (pass-through swap already ran in the script):")
print(f"  cast call {d['hook']} 'K()(uint256)' --rpc-url http://127.0.0.1:8545")
print(f"  cast call {d['hook']} 'observation(bytes32)(bool,uint256,uint256,uint256)' {d['poolId']} --rpc-url http://127.0.0.1:8545")
PY
  fi
fi

if [ "$STARTED" = "1" ]; then
  echo
  echo "Anvil is running (pid $(cat /tmp/jitter-anvil.pid)). Stop with: kill \$(cat /tmp/jitter-anvil.pid)"
fi
