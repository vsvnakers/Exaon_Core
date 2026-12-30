#!/usr/bin/env bash
# Check both memory adapters using the actual source copies prepared for Yosys.
# Run make compare-rv64 first and pass the two measure.sh report directories.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
out=$root/build/ipc
args=(--cc --exe --build -j 4 -DSYNTHESIS --top-module cv -Wno-fatal
      "$root/flows/compare/sim.cpp" "$root/tb/fakeram45_256x32.sv" macro_bank.sv)
(cd "${1:?RV64 report directory}" && verilator "${args[@]}" --Mdir "$out/exram" \
    -CFLAGS -DEX64 -DPROFILE -f rtl/rv64/filelist.f "$root/flows/rv64/perf/ex.sv")
(cd "${2:?CVA6 report directory}" && verilator "${args[@]}" --Mdir "$out/cvram" \
    -CFLAGS -DCVA6 -GDATA_WIDTH=64 -GL1_BYTES=8192 -f cv.f cv.sv)
python3 "$root/flows/rv64/perf/run.py" exram cvram
cmp "$out/new.csv" "$out/exram.csv"
cmp "$out/cv.csv" "$out/cvram.csv"
echo "PASS both SRAM adapters match all 20 RTL runs"
