#!/bin/bash
set -eu
cd /project
flags=(-march=rv64imac -mabi=lp64)
abi=soft
if [[ ${RV64_GC:-0} == 1 ]]; then
    flags=(-march=rv64gc_zba_zbb_zbs -mabi=lp64d -DEXN_LP64D sw/linux/rv64/polynomial.c)
    abi=double
fi
riscv64-unknown-elf-gcc -ffreestanding -O2 -nostdlib -static -o build/rv64/os/init sw/linux/rv64/init.S "${flags[@]}"
riscv64-unknown-elf-readelf -h build/rv64/os/init | grep -q "$abi-float ABI"
