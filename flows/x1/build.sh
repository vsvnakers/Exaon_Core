#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
variant=${1:-four}
out="build/x1/$variant/obj"
config=()
case "$variant" in
  sys2|sys8|phys8)
      config=(-DX1_SYS_GEOMETRY -GINDEX=6 -GLD=1 -GADVANCED=0 -GPREFETCH=0)
      if [[ $variant != phys8 ]]; then config+=(-DEXN_X1_SYSTEM); fi
      if [[ $variant == sys2 ]]; then
          config+=(-GW=2 -GR=16 -GP=64 -GIQ=6 -GBANK_BITS=2)
      else
          config+=(-GW=8 -GR=256 -GP=256 -GIQ=48)
      fi;;
  four) config=(-GW=4);;
  wide|macro|p10|balanced|p11|six|unified|safe|outer|coarse|l1small|bank32) config=(-GW=8 -GR=256 -GP=256 -GIQ=48 -GLD=3 -GST=2 -GMUL=2 -GLQ=96 -GSQ=64)
      if [[ $variant != unified ]]; then config+=(-GCLUSTER=1\'b1); fi
      if [[ $variant == macro ]]; then
          config+=(-DX1_NANGATE tb/fakeram45_256x32.sv flows/openroad/macro_bank.sv)
      fi
      if [[ $variant == p10 ]]; then config+=(-GBALANCE=0); fi
      if [[ $variant == p10 || $variant == balanced ]]; then config+=(-GRESERVE=0); fi
      if [[ $variant == p10 || $variant == balanced || $variant == p11 ]]; then config+=(-GFAST=0); fi
      if [[ $variant == bank32 ]]; then config+=(-GBANK_BITS=5); fi
      if [[ $variant == l1small ]]; then config+=(-GINDEX=6); fi
      if [[ $variant == coarse ]]; then config+=(-GPAIR_DEP=0); fi
      if [[ $variant == safe ]]; then config+=(-GSPECULATE=0); fi
      if [[ $variant == six ]]; then config[0]=-GW=6; fi;;
  base) config=(-GSPECULATE=0 -GADVANCED=0 -GFOLD=0 -GPREFETCH=0);;
  *) exit 2;;
esac
if [[ $variant == outer ]]; then
    config+=(-DX1_OUTER rtl/rv64/exn_outer64.sv rtl/x1/x1_outer.sv)
fi
fd=()
if [[ ${X1_FD:-0} == 1 || ${ACT:-0} == 1 ]]; then
    fd=(-Wno-fatal -DX1_FP_OOO -f rtl/rv64/fd.f)
    out=build/x1/$variant-fd/obj
fi
src=flows/compare/sim.cpp
flags="-DEX64 -DX1"
if [[ ${ACT:-0} == 1 ]]; then
    out=build/x1/act-fd/$variant
    flags="-DEX64 -DACT64 -DX1_ACT"
fi
if [[ ${STRESS:-0} == 1 ]]; then
    src=flows/x1/stress.cpp
    out=build/x1/stress/$variant
    if [[ ${X1_FD:-0} == 1 ]]; then
        out=build/x1/stress-fd/$variant
        flags+=" -DX1_TEST_FD"
    fi
    config+=(-DX1_ASSERT --assert)
    if [[ $variant == outer ]]; then
        config+=(-DX1_DEVICE_TEST)
        flags+=" -DX1_DEVICE_TEST"
    fi
    if [[ $variant == four ]]; then config+=(-DEXN_RV64_NO_B); fi
fi
mkdir -p "$out"
verilator --cc --exe --build -j "${JOBS:-5}" --top cv --Mdir "$out" -DSYNTHESIS \
   -CFLAGS "$flags" ${fd[@]+"${fd[@]}"} -f rtl/rv64/filelist.f -f rtl/x1/filelist.f "${config[@]}" \
   flows/x1/cv.sv "$PWD/$src"
