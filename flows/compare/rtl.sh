#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$PWD/build/compare
export CVA6_REPO_DIR=$PWD/third_party/cva6 TARGET_CFG=fpga_linux_cv32a6
# Apply the upstream compatibility patch only to a disposable build copy.
HPDCACHE_DIR=$(mktemp -d "$out/hpdcache.XXXXXXXX")
export HPDCACHE_DIR
trap 'rm -rf "$HPDCACHE_DIR"' EXIT
git -C "$CVA6_REPO_DIR/core/cache_subsystem/hpdcache" archive HEAD | tar -xf - -C "$HPDCACHE_DIR"
git apply --directory="${HPDCACHE_DIR#"$PWD"/}" "$CVA6_REPO_DIR/verif/patches/hpdcache-bufferable-attribute.patch"
args=(--cc --exe --build -j 6 -DSYNTHESIS "$PWD/flows/compare/sim.cpp")
verilator "${args[@]}" --top-module exn_axi4_top --Mdir "$out/ex" \
  -GICACHE_INDEX_BITS=7 -GDCACHE_INDEX_BITS=7 -GICACHE_BURST_ENABLE=1 -f rtl/filelist.f flows/compare/profile.sv
verilator "${args[@]}" --top-module cv --Mdir "$out/cv" -CFLAGS -DCVA6 -Wno-fatal \
  -F "$CVA6_REPO_DIR/core/Flist.cva6" flows/compare/cv.sv
