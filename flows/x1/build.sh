#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out="build/x1/${1:-four}/obj"
mkdir -p "$out"
config=()
case "${1:-four}" in
  four) config=(-GW=4);;
  wide|six|unified|safe|outer|coarse|l1small) config=(-GW=8 -GR=256 -GP=256 -GIQ=48 -GLD=3 -GST=2 -GMUL=2 -GLQ=96 -GSQ=64)
      if [[ $1 != unified ]]; then config+=(-GCLUSTER=1\'b1); fi
      if [[ $1 == l1small ]]; then config+=(-GINDEX=6); fi
      if [[ $1 == coarse ]]; then config+=(-GPAIR_DEP=0); fi
      if [[ $1 == safe ]]; then config+=(-GSPECULATE=0); fi
      if [[ $1 == six ]]; then config[0]=-GW=6; fi;;
  base) config=(-GSPECULATE=0 -GADVANCED=0 -GFOLD=0 -GPREFETCH=0);;
  *) exit 2;;
esac
if [[ ${1:-four} == outer ]]; then
    config+=(-DX1_OUTER rtl/rv64/exn_outer64.sv rtl/x1/x1_outer.sv)
fi
src=flows/compare/sim.cpp
flags="-DEX64 -DX1"
if [[ ${ACT:-0} == 1 ]]; then
    out=build/x1/act/$1
    mkdir -p "$out"
    flags="-DEX64 -DACT64 -DX1_ACT"
fi
if [[ ${STRESS:-0} == 1 ]]; then
    src=flows/x1/stress.cpp
    out=build/x1/stress/$1
    mkdir -p "$out"
    config+=(-DX1_ASSERT --assert)
    if [[ $1 == outer ]]; then
        config+=(-DX1_DEVICE_TEST)
        flags+=" -DX1_DEVICE_TEST"
    fi
    if [[ $1 == four ]]; then config+=(-DEXN_RV64_NO_B); fi
fi
verilator --cc --exe --build -j "${JOBS:-5}" --top cv --Mdir "$out" -DSYNTHESIS \
   -CFLAGS "$flags" -f rtl/rv64/filelist.f -f rtl/x1/filelist.f "${config[@]}" \
   flows/x1/cv.sv "$PWD/$src"
