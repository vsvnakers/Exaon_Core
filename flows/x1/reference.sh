#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=build/x1/ref
fd=()
if [[ ${1:-} == fd ]]; then
    out+=-fd
    fd=(-Wno-fatal -f rtl/rv64/fd.f)
fi
mkdir -p "$out"
verilator --cc --exe --build -j "${JOBS:-5}" -DSYNTHESIS -DX1_REFERENCE --top-module cv \
    --Mdir "$out/obj" -CFLAGS "-DEX64 -DX1_REFERENCE" ${fd[@]+"${fd[@]}"} -f rtl/rv64/filelist.f \
    flows/rv64/perf/ex.sv "$PWD/flows/compare/sim.cpp"
