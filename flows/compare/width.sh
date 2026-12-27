#!/usr/bin/env bash
# Run after make compare. Keep the same front end, disable only slot 2.
set -eu
cd "$(dirname "$0")/../.."
verilator --cc --exe --build -j 6 -DSYNTHESIS "$PWD/flows/compare/sim.cpp" \
  --top-module exn_axi4_top --Mdir "$PWD/build/compare/narrow" -GDUAL_ISSUE=0 \
  -GICACHE_INDEX_BITS=7 -GDCACHE_INDEX_BITS=7 -GICACHE_BURST_ENABLE=1 \
  -f rtl/filelist.f flows/compare/profile.sv
python3 flows/compare/width.py
