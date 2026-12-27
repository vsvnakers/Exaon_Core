#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/compare
export CVA6_REPO_DIR=$out/cva6 TARGET_CFG=fpga_linux_cv32a6
export HPDCACHE_DIR=$CVA6_REPO_DIR/core/cache_subsystem/hpdcache
args=(--cc --exe --build -j 6 -DSYNTHESIS "$PWD/flows/compare/sim.cpp")
verilator "${args[@]}" --top-module exn_axi4_top --Mdir "$out/ex" \
  -GICACHE_INDEX_BITS=7 -GDCACHE_INDEX_BITS=7 -GICACHE_BURST_ENABLE=1 -f rtl/filelist.f flows/compare/profile.sv
verilator "${args[@]}" --top-module cv --Mdir "$out/cv" -CFLAGS -DCVA6 -Wno-fatal \
  -F "$CVA6_REPO_DIR/core/Flist.cva6" flows/compare/cv.sv
