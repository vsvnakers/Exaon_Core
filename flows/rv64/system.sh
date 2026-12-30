#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=build/rv64/system
bash flows/rv64/pmp.sh
mkdir -p "$out"
iverilog -g2012 -s exn_ftq64_tb -o "$out/ftq" -f rtl/rv64/filelist.f tb/exn_ftq64_tb.sv
vvp "$out/ftq"
for bits in 9 10 11 12; do
    iverilog -g2012 -s exn_l1_64_tb -Pexn_l1_64_tb.BITS=$bits \
        -o "$out/l1" -f rtl/rv64/filelist.f tb/exn_l1_64_tb.sv
    vvp "$out/l1"
done
for prefetch in 0 1; do
    iverilog -g2012 -s exn_fetch64_tb -Pexn_fetch64_tb.PREFETCH=$prefetch \
        -o "$out/fetch" -f rtl/rv64/filelist.f tb/exn_fetch64_tb.sv
    vvp "$out/fetch"
done
if [[ ${TOOLCHAIN:-llvm} == gcc ]]; then
    cc=("${RV_PREFIX:-riscv64-unknown-elf-}gcc")
    objcopy="${RV_PREFIX:-riscv64-unknown-elf-}objcopy"
else
    cc=("${LLVM_BIN:-/usr/lib/llvm-18/bin}/clang" --target=riscv64-unknown-elf -fuse-ld=lld)
    objcopy="${LLVM_BIN:-/usr/lib/llvm-18/bin}/llvm-objcopy"
fi
"${cc[@]}" -march=rv64imac_zicsr_zifencei -mabi=lp64 -mno-relax -nostdlib -static -Wl,--no-relax,-Ttext=0x80000000 flows/rv64/system.S -o "$out/system.elf"
"$objcopy" -O binary "$out/system.elf" "$out/system.bin"
for bypass in 0 1; do
    obj="$out/obj$bypass"
    "${VERILATOR:-verilator}" --cc --exe --build -j 4 -Wall --top-module exn_soc64 \
        "-GLOAD_BYPASS=1'b$bypass" -f rtl/rv64/filelist.f -f rtl/rv64/soc.f --Mdir "$obj" "$PWD/tb/exn_linux64.cpp"
    for mode in 0 1 2; do
        echo "AXI fault mode $mode LOAD_BYPASS=$bypass"
        RV64_FAULT_MODE=$mode "$obj/Vexn_soc64" "$out/system.bin"
    done
done
