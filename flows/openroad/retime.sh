#!/usr/bin/env bash
# Repeat post-CTS repair at another clock target without changing the original run.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
from=${1:?Usage: retime.sh original_dir new_dir period_ns}
out=${2:?Provide a new output directory}
period=${3:?Provide a positive clock period in ns}
[[ "$period" =~ ^[0-9]+([.][0-9]+)?$ ]] && awk -v p="$period" 'BEGIN {exit !(p>0)}' || exit 2
test -s "$from/cts.odb"
mkdir "$out"
cp "$from/cts.odb" "$out/"
sed -E 's/ CLOCK_NS=[^ ]+//g' "$from/config.txt" | sed "s/$/ CLOCK_NS=$period/" >"$out/config.txt"
for flag in ic-sram dc-sram video macros rv64 cv64; do
    if [[ -f "$from/$flag" ]]; then cp "$from/$flag" "$out/"; fi
done
grep -q '^set clk_period ' "$from/constraint.sdc"
sed "s/^set clk_period .*/set clk_period $period/" "$from/constraint.sdc" >"$out/constraint.sdc"
bash "$src/close.sh" "$out"
