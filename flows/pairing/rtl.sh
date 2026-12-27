#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build/pairing
"${CXX:-c++}" -std=c++17 -Wall -Wextra flows/pairing/test.cpp -o build/pairing/test
build/pairing/test
verilator --cc --exe --build -j 6 -DSYNTHESIS --top-module exn_axi4_top \
    --Mdir "$PWD/build/pairing" -GICACHE_INDEX_BITS=7 -GDCACHE_INDEX_BITS=7 \
    -GICACHE_BURST_ENABLE=1 -f rtl/filelist.f flows/compare/profile.sv \
    flows/pairing/observe.sv "$PWD/flows/compare/sim.cpp" "$PWD/flows/pairing/pair.cpp"
