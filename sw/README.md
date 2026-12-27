# Exaon Core Software Stack (`sw/`)

This directory holds the board-support files for running supervisor-mode OS stacks (official **RustSBI** + **Linux 6.6 LTS RV32** + **BusyBox/musl** userland) on **Exaon Core** (`exn_axi4_top` with `ENABLE_CLINT=1`, `ENABLE_PLIC=1`, `ENABLE_UART=1`).

Large upstream source trees (`linux`, `busybox`, `musl`) and Cargo build outputs are intentionally kept out of the RTL repository (or attached as optional git submodules) to keep `Exaon_Core` lightweight.

## Directory Structure

```text
sw/
├── dts/
│   └── exaon.dts                # Exaon Core RV32IMAC Sv32 Device Tree (CLINT, PLIC, NS16550A, 64MB RAM)
├── rustsbi-exaon/               # Official RustSBI (rustsbi 0.4) M-mode firmware for Exaon Core
│   ├── Cargo.toml
│   ├── link.ld
│   └── src/main.rs
├── linux/
│   └── exaon_rv32.fragment      # Upstream Linux 6.6 LTS RV32IMAC Sv32 Kconfig fragment
└── rootfs/                      # Dedicated BusyBox / musl initramfs workspace (submodule-ready)
    ├── README.md                # Instructions for git submodule or out-of-tree BusyBox build
    ├── busybox.fragment         # Minimal RV32IMAC soft-float BusyBox applet config
    └── init                     # Initial /init script mounting /proc, /sys, /dev and exec /bin/sh
```

## Memory & Boot Map (`Vexn_axi4_top`)

| Physical Address | Size | Content |
| :--- | :--- | :--- |
| `0x0010_0000` | 4 KB | SiFive Test Finisher (`0x5555` = clean poweroff, `0x3333` = fail) |
| `0x0200_0000` | 64 KB | Internal CLINT (`msip`, `mtimecmp`, `mtime`) |
| `0x0c00_0000` | 64 MB | Internal SiFive PLIC (Context 0 M-mode, Context 1 S-mode; Source 1 = UART) |
| `0x1000_0000` | 256 B | Internal NS16550A UART (16B RX FIFO, byte-wide MMIO) |
| `0x8000_0000` | 4 MB | M-mode Firmware (`rustsbi-exaon.bin`) |
| `0x8040_0000` | ~58 MB | S-mode Kernel (`Image`) |
| `0x83e0_0000` | 2 MB | Flattened Device Tree (`exaon.dtb`) |

## Building & Running Official RustSBI

Prerequisites: Rust toolchain with `riscv32imac-unknown-none-elf` target, `dtc`, and Verilator.

```sh
# 1. Build the fast 64MB Verilator SoC simulator
make sim-linux

# 2. Compile Device Tree
dtc -I dts -O dtb -o build/exaon.dtb sw/dts/exaon.dts

# 3. Build official RustSBI firmware (rustsbi 0.4)
rustup target add riscv32imac-unknown-none-elf
RUSTFLAGS="-C link-arg=-T$(pwd)/sw/rustsbi-exaon/link.ld" \
cargo build --release --manifest-path sw/rustsbi-exaon/Cargo.toml \
    --target riscv32imac-unknown-none-elf
riscv64-unknown-elf-objcopy -O binary \
    sw/rustsbi-exaon/target/riscv32imac-unknown-none-elf/release/rustsbi-exaon \
    build/rustsbi-exaon.bin

# 4. Boot RustSBI + Kernel + DTB on Exaon Core
./build/verilator/linux/Vexn_axi4_top \
    --bios build/rustsbi-exaon.bin \
    --kernel /path/to/Image \
    --dtb build/exaon.dtb \
    --max-cycles 200000000
```

## Optional Git Submodules (Linux & BusyBox)

See [rootfs/README.md](rootfs/README.md) for attaching upstream BusyBox (and Linux / musl) as optional submodules or building an out-of-tree RV32IMAC soft-float `initramfs.cpio`.
