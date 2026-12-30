#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
OUT=$PWD/build/ipc
mkdir -p "$OUT"
# Verilator dependencies can contain paths relative to the detached
# worktree. Never reuse its makefile after compare.sh removes that tree.
obj=$(mktemp -d "$OUT/obj.XXXXXXXX")
trap 'rm -rf "$obj"' EXIT
args=(--cc --exe --build -j 5 -DSYNTHESIS "$PWD/flows/compare/sim.cpp")
case "$1" in
    cv)
        source flows/rv64/perf/cva6.sh
        verilator "${args[@]}" --top-module cv --Mdir "$obj" -CFLAGS -DCVA6 -Wno-fatal \
          -GDATA_WIDTH=64 -GL1_BYTES=8192 -F "$CVA6_REPO_DIR/core/Flist.cva6" flows/compare/cv.sv ;;
    rv32)
        (cd "${BASE32:?}" && verilator "${args[@]}" --top-module exn_axi4_top --Mdir "$obj" \
          -GICACHE_INDEX_BITS=7 -GDCACHE_INDEX_BITS=7 -GICACHE_BURST_ENABLE=1 -f rtl/filelist.f) ;;
    old|p0|p1|p2|new|bimodal|noras|base|nopred|nopref|l1small|l1large|cluster|nostream|bypass)
        args+=(-DPROFILE)
        if [[ $1 != old && $1 != p0 && $1 != p1 ]]; then args+=(-DPROFILE_FTQ); fi
        if [[ $1 == nopred ]]; then args+=(-DNO_PREDICT); fi
        if [[ $1 == nopref ]]; then args+=(-DNO_PREFETCH); fi
        if [[ $1 == l1small ]]; then args+=(-DCACHE_BITS=10); fi
        if [[ $1 == l1large ]]; then args+=(-DCACHE_BITS=12); fi
        if [[ $1 == bypass ]]; then args+=(-DLOAD_BYPASS); fi
        if [[ $1 == nostream ]]; then args+=(-DNO_STREAM); fi
        if [[ $1 == cluster || $1 == nostream ]]; then args+=(-DCLUSTER64 -f rtl/rv64/cluster.f); fi
        wrapper=$PWD/flows/rv64/perf/ex.sv
        (cd "${SOURCE_ROOT:-$PWD}" && verilator "${args[@]}" --top-module cv --Mdir "$obj" -CFLAGS -DEX64 \
          -f rtl/rv64/filelist.f "$wrapper") ;;
    *) exit 2 ;;
esac
mkdir -p "$OUT/$1"
exe=Vcv
if [[ $1 == rv32 ]]; then exe=Vexn_axi4_top; fi
cp "$obj/$exe" "$OUT/$1/$exe"
