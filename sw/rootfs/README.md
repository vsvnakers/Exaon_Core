# Exaon Core Rootfs & BusyBox Workspace (`sw/rootfs/`)

This directory isolates the Linux userland rootfs configuration (`init`, BusyBox applet config) from the core RTL so upstream userland sources can be attached cleanly as optional `git submodule`s or built out-of-tree.

## Contents

- `init`: PID 1 shell script that mounts `/proc`, `/sys`, `/dev` and launches interactive `/bin/sh`.
- `busybox.fragment`: Minimal RV32IMAC static BusyBox applet configuration (`ash`, coreutils, `procps`, `mount`, `poweroff`).

## Option A: Track BusyBox as a Git Submodule

When ready to pin a specific BusyBox tree inside this repository:

```sh
git submodule add https://git.busybox.net/busybox sw/rootfs/busybox
git -C sw/rootfs/busybox checkout 1_36_1
```

(Likewise, upstream Linux or musl can be added under `sw/linux/src` or `sw/rootfs/musl` without polluting RTL commits.)

## Option B: Out-of-Tree RV32IMAC Soft-Float Build

Because Exaon Core implements **RV32IMAC** (no F/D FPU), userland must be compiled with `-march=rv32imac -mabi=ilp32` against a matching RV32 soft-float C library (such as `musl` or a multilib `riscv32-linux-gnu` toolchain):

```sh
# 1. Configure BusyBox from allnoconfig + busybox.fragment
make -C /path/to/busybox allnoconfig
cat sw/rootfs/busybox.fragment >> /path/to/busybox/.config
yes "" | make -C /path/to/busybox oldconfig

# 2. Build static RV32IMAC binary (replace CC with your RV32 ilp32 musl/glibc wrapper)
make -C /path/to/busybox -j$(nproc) CC=riscv32-unknown-linux-musl-gcc busybox

# 3. Package initramfs.cpio
mkdir -p /tmp/exaon-rootfs/{bin,sbin,etc,proc,sys,dev,tmp}
cp /path/to/busybox/busybox /tmp/exaon-rootfs/bin/busybox
cp sw/rootfs/init /tmp/exaon-rootfs/init
chmod +x /tmp/exaon-rootfs/bin/busybox /tmp/exaon-rootfs/init
for app in sh ash uname cat ls echo ps free uptime dmesg mount umount mkdir rm cp mv grep wc head tail sleep true false pwd poweroff reboot halt; do
    ln -sf busybox /tmp/exaon-rootfs/bin/$app
done
(cd /tmp/exaon-rootfs && find . -print0 | cpio --null -ov --format=newc > /tmp/initramfs.cpio)
```

Then embed `/tmp/initramfs.cpio` into the Linux 6.6 RV32 kernel build using `sw/linux/exaon_rv32.fragment` (`CONFIG_INITRAMFS_SOURCE="/tmp/initramfs.cpio"`).
