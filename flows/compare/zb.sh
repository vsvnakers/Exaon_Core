#!/usr/bin/env bash
# Build a separate ISA experiment, preserving make compare images and reports.
set -eu
cd "$(dirname "$0")/../.."
bash flows/compare/programs.sh zb
verilator --cc --exe --build -j 6 -DSYNTHESIS -DEXN_ZBA_ZBB "$PWD/flows/compare/sim.cpp" \
  --top-module exn_axi4_top --Mdir "$PWD/build/compare/zb" \
  -GICACHE_INDEX_BITS=7 -GDCACHE_INDEX_BITS=7 -GICACHE_BURST_ENABLE=1 \
  -f rtl/filelist.f flows/compare/profile.sv
python3 flows/compare/zb.py
