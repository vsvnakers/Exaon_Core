#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=build/x1/stress
isa=rv64imac_zicsr_zifencei
abi=lp64
sources=(flows/x1/atomics.c)
if [[ ${X1_FD:-0} == 1 ]]; then
    isa=rv64imafdc_zicsr_zifencei
    abi=lp64d
    sources+=(sw/linux/rv64/polynomial.c)
    out+=-fd
fi
mkdir -p "$out"
prefix=${RV_PREFIX:-$PWD/build/compare/xpack-riscv-none-elf-gcc-15.2.0-1/bin/riscv-none-elf-}
cc=("${prefix}gcc")
if [[ ${TOOLCHAIN:-gcc} == llvm ]]; then
    cc=("${LLVM_BIN:-/usr/lib/llvm-18/bin}/clang" --target=riscv64-unknown-elf)
fi
flags=(-march="$isa" -mabi="$abi" -mcmodel=medany -ffreestanding -O2)
objects=()
for src in "${sources[@]}"; do
    obj="$out/$(basename "$src" .c).o"
    "${cc[@]}" "${flags[@]}" -c "$src" -o "$obj"
    objects+=("$obj")
done
"${prefix}gcc" "${flags[@]}" -DX1_TEST_FD="${X1_FD:-0}" -nostdlib \
   -Wl,--no-relax,-Ttext=0x80000000 flows/x1/stress.S "${objects[@]}" -o "$out/test.elf"
"${prefix}objcopy" -O binary "$out/test.elf" "$out/test.bin"
for v in "${@:-wide}"; do
    STRESS=1 bash flows/x1/build.sh "$v"
    spec=1
    if [[ $v == base || $v == safe ]]; then spec=0; fi
    "$out/$v/Vcv" "$out/test.bin" "${SEEDS:-64}" "$spec"
done
