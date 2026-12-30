#!/bin/bash
set -eu
cd /tmp
out=/project/build/rv64/os
tar xzf "$out/sbi.tgz"
mkdir -p /tmp/link
ln -sf /usr/bin/riscv64-linux-gnu-ld /tmp/link/ld.bfd
ln -sf /usr/bin/riscv64-linux-gnu-ld /tmp/link/ld
make -C opensbi-1.5.1 -j6 CROSS_COMPILE=riscv64-unknown-elf- CC='riscv64-unknown-elf-gcc -B/tmp/link/' \
    PLATFORM=generic PLATFORM_RISCV_XLEN=64 PLATFORM_RISCV_ISA=rv64imac_zicsr_zifencei PLATFORM_RISCV_ABI=lp64 \
    FW_JUMP_ADDR=0x80200000 FW_JUMP_FDT_ADDR=0x87000000 LD=riscv64-linux-gnu-ld FW_PAYLOAD=n FW_DYNAMIC=n
cp opensbi-1.5.1/build/platform/generic/firmware/fw_jump.{bin,elf} "$out/"
