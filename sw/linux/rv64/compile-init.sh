#!/bin/bash
set -eu
cd /project
riscv64-unknown-elf-gcc -march=rv64imac -mabi=lp64 -nostdlib -static -o build/rv64/os/init sw/linux/rv64/init.S
riscv64-unknown-elf-readelf -h build/rv64/os/init | grep -q 'soft-float ABI'
