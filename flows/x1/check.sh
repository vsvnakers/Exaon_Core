#!/usr/bin/env bash
# Structural SRAM/port audit, without replacing multiported arrays by flops.
set -euo pipefail
cd "$(dirname "$0")/../.."
image=$(awk -F= '/^image=openroad\/orfs@/{print $2}' flows/openroad/measure.sh)
mkdir -p build/x1
for kind in four wide; do
    opt=
    if [[ $kind == wide ]]; then opt="-GW=8 -GR=256 -GP=256 -GIQ=48 -GLD=3 -GST=2 -GMUL=2 -GLQ=96 -GSQ=64 -GCLUSTER=1"; fi
    cmd="plugin -i slang; read_slang --top x1_core $opt -DSYNTHESIS -f rtl/rv64/filelist.f -f rtl/x1/filelist.f; hierarchy -check -top x1_core; memory_collect; stat; select -assert-none t:\$dlatch"
    log=build/x1/$kind-yosys.log
    docker run --rm --platform linux/amd64 --network none --ulimit core=0 \
      --entrypoint /OpenROAD-flow-scripts/tools/install/yosys/bin/yosys \
      -v "$PWD:/src:ro" -w /src "$image" -p "$cmd" >"$log" 2>&1 || { tail -20 "$log"; exit 1; }
    tail -24 "$log"
done
