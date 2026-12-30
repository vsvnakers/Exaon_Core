#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=build/x1/ref
mkdir -p "$out"
verilator --cc --exe --build -j "${JOBS:-5}" -DSYNTHESIS -DX1_REFERENCE --top-module cv \
    --Mdir "$out/obj" -CFLAGS "-DEX64 -DX1_REFERENCE" -f rtl/rv64/filelist.f \
    flows/rv64/perf/ex.sv "$PWD/flows/compare/sim.cpp"
