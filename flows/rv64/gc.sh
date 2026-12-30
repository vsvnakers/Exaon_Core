#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=build/rv64/gc
mkdir -p "$out"
args=(-DSYNTHESIS)
if [[ ${TRACE_ACT:-0} == 1 ]]; then args+=(-DTRACE_ACT); fi
if [[ ${RV64_BYPASS:-0} == 1 ]]; then args+=(-DLOAD_BYPASS); fi
if [[ ${RV64_CLUSTER:-0} == 1 ]]; then args+=(-DCLUSTER64 -f rtl/rv64/cluster.f); fi
verilator --cc --exe --build -j 5 "${args[@]}" -Wno-fatal --top-module cv \
    -f rtl/rv64/fd.f -f rtl/rv64/filelist.f flows/rv64/perf/ex.sv \
    --Mdir "$out/obj" -CFLAGS "-DEX64 -DACT64" "$PWD/flows/compare/sim.cpp"
if [[ ${TOOLCHAIN:-gcc} == llvm ]]; then
    bin=${LLVM_BIN:-/usr/lib/llvm-18/bin}
    cc=("$bin/clang" --target=riscv64-unknown-elf -fuse-ld=lld)
    objcopy="$bin/llvm-objcopy"
    nm="$bin/llvm-nm"
else
    prefix=${RV_PREFIX:-riscv-none-elf-}
    cc=("${prefix}gcc")
    objcopy=${prefix}objcopy
    nm=${prefix}nm
fi
"${cc[@]}" -march=rv64gc_zba_zbb_zbs -mabi=lp64d -mcmodel=medany -O2 -ffreestanding \
    -nostdlib -static -Wl,--no-relax,-Ttext=0x80000000 flows/rv64/gc.S sw/linux/rv64/polynomial.c -o "$out/test.elf"
"$objcopy" -O binary "$out/test.elf" "$out/test.bin"
"$out/obj/Vcv" "$out/test.bin" "$("$nm" "$out/test.elf" | awk '$3=="tohost"{print $1}')"
echo 'RV64 LP64D PASS'
