#!/bin/bash
set -euo pipefail
cd /tmp
out=/project/build/rv64/os
tar xJf "$out/br.tar.xz"
mkdir -p overlay
install -m755 "$out/init" overlay/init
cd buildroot-2025.02.1
mkdir -p dl/{toolchain-external-bootlin,musl-compat-headers,patchelf}
cp "$out/queue.h" dl/musl-compat-headers/
cp "$out/patchelf-0.13.tar.bz2" dl/patchelf/
cp "$out/toolchain.tar.xz" dl/toolchain-external-bootlin/riscv64-lp64d--musl--stable-2024.05-1.tar.xz
make BR2_DEFCONFIG=/project/sw/linux/rv64/target.config defconfig
make -j6 target-finalize
cd output/target
rm -f THIS_IS_NOT_YOUR_ROOT_FILESYSTEM
cmp init "$out/init"
find . -print0 | sort -z | cpio --null -o -H newc --owner=0:0 >"$out/full.cpio"
