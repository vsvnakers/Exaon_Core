#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
OUT=$PWD/build/ipc
mkdir -p "$OUT"
args=(--cc --exe --build -j 5 -DSYNTHESIS "$PWD/flows/compare/sim.cpp")
case "$1" in
    cv)
        source flows/rv64/perf/cva6.sh
        verilator "${args[@]}" --top-module cv --Mdir "$OUT/cv" -CFLAGS -DCVA6 -Wno-fatal \
          -GDATA_WIDTH=64 -GL1_BYTES=8192 -F "$CVA6_REPO_DIR/core/Flist.cva6" flows/compare/cv.sv ;;
    rv32)
        (cd "${BASE32:?}" && verilator "${args[@]}" --top-module exn_axi4_top --Mdir "$OUT/rv32" \
          -GICACHE_INDEX_BITS=7 -GDCACHE_INDEX_BITS=7 -GICACHE_BURST_ENABLE=1 -f rtl/filelist.f) ;;
    old|new|nopred|nopref|l1small|l1large)
        if [[ $1 != old ]]; then args+=(-DPROFILE); fi
        if [[ $1 == nopred ]]; then args+=(-DNO_PREDICT); fi
        if [[ $1 == nopref ]]; then args+=(-DNO_PREFETCH); fi
        if [[ $1 == l1small ]]; then args+=(-DCACHE_BITS=9); fi
        if [[ $1 == l1large ]]; then args+=(-DCACHE_BITS=11); fi
        wrapper=$PWD/flows/rv64/perf/ex.sv
        (cd "${SOURCE_ROOT:-$PWD}" && verilator "${args[@]}" --top-module cv --Mdir "$OUT/$1" -CFLAGS -DEX64 \
          -f rtl/rv64/filelist.f "$wrapper") ;;
    *) exit 2 ;;
esac
