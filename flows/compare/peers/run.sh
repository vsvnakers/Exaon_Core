#!/usr/bin/env bash
# Run after make compare. Check out only the RTL for each peer.
set -euo pipefail
export src="$(cd "$(dirname "$0")" && pwd)"
cd "$src/../../.."
bash flows/compare/deps.sh peers
mkdir -p build/peers
cd build/peers
for dir in ibex cv32e40p cv32e40x scr1; do
    bash "$src/build.sh" "$dir" > "$dir.build.log" 2>&1 || { tail -25 "$dir.build.log"; exit 1; }
done
python3 "$src/compare.py"
