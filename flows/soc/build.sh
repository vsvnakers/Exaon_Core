#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$PWD/build/soc
mkdir -p "$out"
case ${1:-p1} in
    int8) args=(-GBOOT=1 -GL1_BITS=8 "-GSLC_TWO_WAY=1'b1" -DEXN_VECTOR -DEXN_DP4A);;
    boot0) args=(-GBOOT=1 -GL2_BITS=0 -GSLC_BITS=0 -GPREFETCH=0);;
    boot8) args=(-GBOOT=1 -GL1_BITS=8);;
    boot1) args=(-GBOOT=1);;
    p0) args=(-GL2_BITS=0 -GSLC_BITS=0 -GPREFETCH=0);;
    l2) args=(-GSLC_BITS=0 -GPREFETCH=0);;
    caches) args=(-GPREFETCH=0);;
    l3_256x2) args=(-GL1_BITS=8 -GSLC_BITS=13 "-GSLC_TWO_WAY=1'b1");;
    l3_512x2) args=(-GL1_BITS=8 -GSLC_BITS=14 "-GSLC_TWO_WAY=1'b1");;
    large) args=(-GL1_BITS=9);;
    p1) args=(-GL1_BITS=7);;
    wide) args=(-GL1_BITS=8);;
    *) exit 2;;
esac
"${VERILATOR:-verilator}" --cc --exe --build -j 5 --top-module exn_soc_tb "${args[@]}" \
  --Mdir "$out/${1:-p1}" -f rtl/filelist.f -f rtl/soc/filelist.f tb/exn_soc_tb.sv "$PWD/tb/exn_soc_main.cpp"
