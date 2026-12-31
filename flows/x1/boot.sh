#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
obj=build/x1/system
images=build/rv64/os
args=(-DSYNTHESIS -DEXN_X1_SYSTEM -CFLAGS -DEXN_X1_SYSTEM -Wno-fatal)
if [[ ${X1_FD:-0} == 1 ]]; then
    obj+=-fd
    images+=-gc
    args+=(-DX1_FP_OOO -f rtl/rv64/fd.f -CFLAGS -DEXN_LP64D)
fi
if [[ ${X1_WIDE:-0} == 1 ]]; then
    obj+=-wide
    args+=(-DEXN_X1_WIDE)
fi
if [[ ${X1_MACRO:-0} == 1 ]]; then
    obj+=-macro
    args+=(-DX1_NANGATE -DX1_SRAM64 tb/fakeram45_64x32.sv flows/openroad/macro_bank.sv)
fi
images=${RV64_IMAGES:-$images}
if [[ ${1:-} == wave ]]; then
    obj=$(mktemp -d)
    trap 'rm -rf "$obj"' EXIT
    args+=(--trace --trace-depth 5 --trace-max-array 8 --timescale-override 1ns/1ps)
elif [[ ${1:-} != directed ]]; then
    for f in fw_jump.bin Image board.dtb; do
        [[ -s "$images/$f" ]] || { echo "Missing $images/$f. Run make linux64-image RV64_GC=${X1_FD:-0}." >&2; exit 2; }
    done
fi
if [[ ${TRACE_SYSTEM:-0} == 1 ]]; then args+=(-DX1_TRACE_SYSTEM); obj+=-trace; fi
mkdir -p "$obj"
"${VERILATOR:-verilator}" -MAKEFLAGS OPT_FAST=-O3 --cc --exe --build -j "${JOBS:-5}" "${args[@]}" --top-module exn_soc64 \
    -f rtl/rv64/filelist.f -f rtl/x1/filelist.f rtl/x1/x1_axi64.sv -f rtl/rv64/soc.f \
    --Mdir "$obj" "$PWD/tb/exn_linux64.cpp"
if [[ ${1:-} == wave ]]; then
    clang-18 --target=riscv64-unknown-elf -fuse-ld=lld -DEXN_X1_SYSTEM \
        -march=rv64imac_zicsr_zifencei -mabi=lp64 -nostdlib -static \
        -Wl,-Ttext=0x80000000,--no-relax flows/rv64/system.S -o "$obj/system.elf"
    llvm-objcopy-18 -O binary "$obj/system.elf" "$obj/system.bin"
    RV64_FAULT_MODE=2 X1_VCD="${X1_VCD:?}" "$obj/Vexn_soc64" "$obj/system.bin"
    test -s "$X1_VCD"
elif [[ ${1:-} == directed ]]; then
    prefix=${RV_PREFIX:-$PWD/build/compare/xpack-riscv-none-elf-gcc-15.2.0-1/bin/riscv-none-elf-}
    "${prefix}gcc" -DEXN_X1_SYSTEM -march=rv64imac_zicsr_zifencei -mabi=lp64 -nostdlib -Wl,-Ttext=0x80000000,--no-relax flows/rv64/system.S -o "$obj/system.elf"
    "${prefix}objcopy" -O binary "$obj/system.elf" "$obj/system.bin"
    for f in 0 1 2; do RV64_FAULT_MODE=$f "$obj/Vexn_soc64" "$obj/system.bin"; done
else
    exec "$obj/Vexn_soc64" "$images/fw_jump.bin" "$images/Image" "$images/board.dtb"
fi
