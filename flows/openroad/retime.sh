#!/usr/bin/env bash
# Repeat post-CTS repair at another clock target without changing the original run.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
from=${1:?Usage: retime.sh original_dir new_dir period_ns}
out=${2:?Provide a new output directory}
period=${3:?Provide a positive clock period in ns}
[[ "$period" =~ ^[0-9]+([.][0-9]+)?$ ]] && awk -v p="$period" 'BEGIN {exit !(p>0)}' || exit 2
checkpoint=cts.odb
if [[ ${FROM_CLOSED:-0} == 1 ]]; then checkpoint=closed.odb; fi
test -s "$from/$checkpoint"
mkdir "$out"
cp "$from/$checkpoint" "$out/cts.odb"
printf '%s/%s\n' "$from" "$checkpoint" >"$out/source.txt"
sed -E 's/ CLOCK_NS=[^ ]+//g' "$from/config.txt" | sed "s/$/ CLOCK_NS=$period/" >"$out/config.txt"
for flag in ic-sram dc-sram video macros rv64 cv64; do
    if [[ -f "$from/$flag" ]]; then cp "$from/$flag" "$out/"; fi
done
grep -q '^set clk_period ' "$from/constraint.sdc"
sed "s/^set clk_period .*/set clk_period $period/" "$from/constraint.sdc" >"$out/constraint.sdc"
bash "$src/close.sh" "$out"
