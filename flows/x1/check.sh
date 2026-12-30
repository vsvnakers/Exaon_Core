#!/usr/bin/env bash
# Structural SRAM/port audit, without replacing multiported arrays by flops.
set -euo pipefail
cd "$(dirname "$0")/../.."
image=$(awk -F= '/^image=openroad\/orfs@/{print $2}' flows/openroad/measure.sh)
mkdir -p build/x1
configs=(four wide macro)
if [[ $# -gt 0 ]]; then configs=("$@"); fi
for kind in "${configs[@]}"; do
    case "$kind" in four|wide|macro|wide-fd) ;; *) exit 2;; esac
    opt=
    if [[ $kind != four ]]; then opt="-GW=8 -GR=256 -GP=256 -GIQ=48 -GLD=3 -GST=2 -GMUL=2 -GLQ=96 -GSQ=64 -GCLUSTER=1"; fi
    if [[ $kind == wide-fd ]]; then opt+=" -DX1_FP_OOO -f rtl/rv64/fd.f"; fi
    cmd="plugin -i slang; read_slang --top x1_core $opt -DSYNTHESIS -f rtl/rv64/filelist.f -f rtl/x1/filelist.f; hierarchy -check -top x1_core; memory_collect; stat; tee -q -o /out/$kind-mem.txt dump t:\$mem_v2; select -assert-none t:\$dlatch"
    if [[ $kind == wide-fd ]]; then
        # Slang lowers the exposed commit file to flops when the queue
        # observes all 32 registers. Inspect the actual Q driver.
        cmd+="; tee -q -o /out/fp-regs.txt dump w:serial_unit.fpu.regs; tee -q -o /out/fp-drivers.txt dump w:serial_unit.fpu.regs %ci1 t:\$dff %i"
    fi
    if [[ $kind == macro ]]; then
        lib=/OpenROAD-flow-scripts/flow/platforms/nangate45/lib/fakeram45_256x32.lib
        cmd="read_liberty -lib $lib; plugin -i slang; read_slang --top x1_core $opt -DSYNTHESIS -DX1_NANGATE flows/openroad/macro_bank.sv -f rtl/rv64/filelist.f -f rtl/x1/filelist.f; hierarchy -check -top x1_core; memory_collect; opt_clean; opt_expr; opt_merge; opt_clean; memory_share -nosat; select -assert-count 128 t:fakeram45_256x32; select -assert-none t:\$dlatch; stat; write_rtlil /out/core.il"
    fi
    log=build/x1/$kind-yosys.log
    docker run --rm --platform linux/amd64 --network none --ulimit core=0 \
      --entrypoint /OpenROAD-flow-scripts/tools/install/yosys/bin/yosys \
      -v "$PWD:/src:ro" -v "$PWD/build/x1:/out" -w /src "$image" -p "$cmd" >"$log" 2>&1 || { tail -20 "$log"; exit 1; }
    tail -24 "$log"
    if [[ $kind == macro ]]; then
        test -s build/x1/core.il
    else
        python3 flows/x1/ports.py "$kind"
    fi
done
