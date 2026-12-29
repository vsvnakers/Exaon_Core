#!/usr/bin/env bash
# Run inside Linux with an extracted, writable Linux 6.6 tree.
set -euo pipefail
cd "$(dirname "$0")/../../.."
root=$PWD
out=$root/build/os
mkdir -p "$out"
export ARCH=riscv CROSS_COMPILE=${CROSS_COMPILE:-riscv64-unknown-elf-}
# Bare-metal ld lacks -shared, which the RISC-V VDSO needs.
export LD=${LD:-riscv64-linux-gnu-ld}
export KBUILD_BUILD_USER=exaon KBUILD_BUILD_HOST=rv32 KBUILD_BUILD_VERSION=1
export KBUILD_BUILD_TIMESTAMP="2023-10-30 00:00:00 UTC"
"${CROSS_COMPILE}gcc" -march=rv32imac -mabi=ilp32 -Os -nostdlib -static -fno-builtin -fno-strict-aliasing -msmall-data-limit=0 -Wl,--no-relax -o "$out/init" sw/linux/demo/game.c
cat >"$out/init.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
nod /dev/mem 0600 0 0 c 1 1
file /init $out/init 0755 0 0
LIST
dtc -I dts -O dtb -o "$out/exaon.dtb" sw/dts/exaon.dts
cd "${LINUX_SRC:?set LINUX_SRC to a dedicated Linux 6.6 source tree}"
if ! grep -q 'Exaon traps unaligned' arch/riscv/kernel/cpufeature.c; then
    patch -p1 <"$root/sw/linux/demo/aligned-only.patch"
fi
make LD="$LD" tinyconfig
scripts/kconfig/merge_config.sh -m .config "$root/sw/linux/exaon_rv32.fragment"
scripts/config -d ARCH_RV64I -e NONPORTABLE -e ARCH_RV32I -e DEVMEM -d STRICT_DEVMEM -e PRINTK -e EXPERT -e INITRAMFS_COMPRESSION_NONE --set-str INITRAMFS_SOURCE "$out/init.list"
make LD="$LD" olddefconfig
grep -qx CONFIG_32BIT=y .config
make LD="$LD" -j"${JOBS:-8}" Image
cp arch/riscv/boot/Image .config "$out"
