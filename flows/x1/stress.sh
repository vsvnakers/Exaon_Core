#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=build/x1/stress
mkdir -p "$out"
prefix=${RV_PREFIX:-$PWD/build/compare/xpack-riscv-none-elf-gcc-15.2.0-1/bin/riscv-none-elf-}
"${prefix}gcc" -march=rv64imc_zicsr_zifencei -mabi=lp64 -mcmodel=medany -nostdlib \
   -Wl,--no-relax,-Ttext=0x80000000 flows/x1/stress.S -o "$out/test.elf"
"${prefix}objcopy" -O binary "$out/test.elf" "$out/test.bin"
for v in "${@:-wide}"; do
    STRESS=1 bash flows/x1/build.sh "$v"
    spec=1
    if [[ $v == base || $v == safe ]]; then spec=0; fi
    "$out/$v/Vcv" "$out/test.bin" "${SEEDS:-64}" "$spec"
done
