#!/usr/bin/env bash
# Deploy Bounty Hall to Onyx testnet. Needs testnet GNOT on the deployer (faucet.gno.land).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
K="$HOME/workspace/tools/gno/gnokey"
REMOTE=https://rpc.onyx.testnets.gno.land:443
ADDR=g1c0tcvwfha6jzrmrza26hxs8f9mx420vagz3sam
$K query bank/balances/$ADDR -remote $REMOTE
cat "$ROOT/.secrets/keypass.txt" | $K maketx addpkg \
  -pkgpath gno.land/r/$ADDR/bountyhall -pkgdir "$ROOT/r/bountyhall" \
  -gas-fee 41000ugnot -gas-wanted 40000000 -max-deposit 5000000ugnot \
  -chainid onyx-1 -remote $REMOTE --home "$ROOT/.secrets/gnokey" -insecure-password-stdin hallkeeper
