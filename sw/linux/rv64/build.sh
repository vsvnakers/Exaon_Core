#!/bin/bash
set -eu
out=/project/build/rv64/os
cd /project
export ARCH=riscv CROSS_COMPILE=riscv64-unknown-elf-
ld=riscv64-linux-gnu-ld
board=exaon64
fpu=-d
expected='# CONFIG_FPU is not set'
if [[ ${RV64_GC:-0} == 1 ]]; then
    board=exaon64-gc
    fpu=-e
    expected=CONFIG_FPU=y
fi
dtc -I dts -O dtb -o "$out/board.dtb" "sw/dts/$board.dts"
cat >"$out/init.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1

LIST
cd /tmp
bash /project/sw/linux/rv64/sbi.sh >"$out/sbi.log"
root=$(mktemp -d)
(cd "$root" && cpio -id <"$out/full.cpio")
tar xJf /project/build/os/linux.tar.xz
cmp "$root/init" "$out/init"
grep -qx 'Exaon Buildroot RV64' "$root/etc/issue"
cd linux-6.6
make LD=$ld tinyconfig
sed 's/RV32I/RV64I/g' /project/sw/linux/exaon_rv32.fragment > /tmp/frag
scripts/kconfig/merge_config.sh -m .config /tmp/frag
scripts/config -d ARCH_RV32I -e ARCH_RV64I -e EXPERT -d RELOCATABLE -d RANDOMIZE_BASE \
    -d RISCV_ISA_V "$fpu" FPU -e INITRAMFS_COMPRESSION_NONE --set-str INITRAMFS_SOURCE "$root $out/init.list"
make LD=$ld olddefconfig
grep -qx CONFIG_64BIT=y .config
grep -qx "$expected" .config
make LD=$ld -j8 Image
cp arch/riscv/boot/Image .config vmlinux "$out"
