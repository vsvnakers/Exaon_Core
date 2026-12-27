# Exaon Core

[![CI](https://github.com/vsvnakers/Exaon_Core/actions/workflows/ci.yml/badge.svg)](https://github.com/vsvnakers/Exaon_Core/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![ISA](https://img.shields.io/badge/ISA-RV32IMAC%20%2B%20Sv32-0ea5e9.svg)](docs/architecture.md)
[![RTL](https://img.shields.io/badge/RTL-Verilog--2005-10b981.svg)](rtl/filelist.f)
[![FuseSoC](https://img.shields.io/badge/FuseSoC-CAPI%3D2-8b5cf6.svg)](exaon_core.core)

Exaon Core is a synthesizable **RV32IMAC + Zicsr + Zifencei** scalar processor core and minimal Linux-capable SoC with an AXI4 master interface, written in pure Verilog-2001/2005 (`exn_*`). It supports **M/S/U privilege modes**, an **Sv32 MMU** with hardware page-table walking, **CLINT**, **SiFive PLIC**, and **NS16550A UART**, and serves as the scalar compute and control core for an extensible heterogeneous SoC platform.

![Exaon Core SoC & Microarchitecture](docs/assets/exaon_soc_architecture.svg)

## Key Features

- **ISA & Privilege**: **RV32IMAC + Zicsr + Zifencei** with **M/S/U privilege modes**, trap delegation (`medeleg`/`mideleg`), full Supervisor CSRs (`sstatus`/`sie`/`sip`/`stvec`/`sscratch`/`sepc`/`scause`/`stval`/`satp`), PMP (`pmpcfg0`/`pmpaddr0..3`), `SRET`, `SFENCE.VMA`, `WFI`, and 64-bit `mcycle`/`minstret`/`time` counters
- **5-Stage Pipeline**: In-order `IF -> ID -> EX -> MEM -> WB` pipeline with full EX/MEM/WB forwarding, 4-halfword `exn_ifetch` prefetch queue + RV32C 16-bit decompressor (`exn_rvc_dec`), and atomic `LR.W`/`SC.W`/`AMO*.W` RMW execution (`exn_amo_alu`)
- **Branch Prediction**: `exn_bpu` with halfword-indexed 32-entry BTB, 2-bit saturating BHT, 4-entry RAS, and same-cycle predicted-taken fetch redirect
- **Multiply / Divide**: Flushable 3-stage pipelined 32x32 multiplier (`exn_mul_pipe`) + standalone 32-cycle restoring divider (`exn_div`)
- **Sv32 MMU**: `exn_mmu` with 16-entry fully-associative ITLB and 16-entry DTLB, 0-cycle hit pass-through, 4KB/4MB megapage 2-level hardware PTW walking coherently through L1D, and `SUM`/`MXR`/`MPRV`/`A`/`D` checks
- **Caches**: 2-way set-associative 16B-line L1 I-cache (`exn_icache`) with store snooping and 2-way Write-Back / Write-Allocate L1 D-cache (`exn_dcache`) with uncached MMIO bypass and `FENCE`/`FENCE.I` dirty flush
- **SoC Peripherals & Bus**: AXI4 master top (`exn_axi4_top`) with concurrent read/write arbitration (`exn_axi_arbiter`), 4-beat INCR bursts, and optional integrated `exn_clint` (`msip`/`mtime`/`mtimecmp`), `exn_plic` (M/S contexts), and `exn_uart16550` (NS16550A with 16B RX FIFO)
- **Software & Firmware**: Official **RustSBI (`rustsbi 0.4`)** board firmware (`sw/rustsbi-exaon`) verified booting and handing off to S-mode on the 64MB Verilator SoC harness, plus board DTS (`sw/dts/exaon.dts`), Linux 6.6 LTS RV32 Kconfig fragment (`sw/linux/`), and a dedicated submodule-ready rootfs workspace (`sw/rootfs/`)
- **Verification & EDA**: Built-in C++17 RV32IMAC+Sv32 golden ISS DiffTest checking every retired instruction and trap across 12 compliance/benchmark programs, 21,152-vector mul/div unit tests, and modular Verilator, Yosys, OpenROAD, ZeBu, and cocotb flows (0 Verilator `-Wall` warnings; pure Verilog-2005 Yosys clean)

## Directory Layout

```text
rtl/
├── core/        # 5-stage core, ifetch, rvc_dec, bpu, decoder, ALU, amo_alu, mul_pipe, div, CSR
├── mmu/         # Sv32 MMU with 16-entry ITLB/DTLB and L1D-coherent hardware PTW (exn_mmu)
├── cache/       # 2-way I-cache (exn_icache) and 2-way write-back D-cache (exn_dcache)
├── bus/         # Concurrent AXI4 arbiter, router, CLINT, SiFive PLIC, and NS16550A UART
├── top/         # AXI4 master top-level wrapper (exn_axi4_top)
└── filelist.f   # Ordered synthesis & simulation filelist (23 Verilog-2005 modules)
tb/
├── exn_muldiv_tb.cpp    # 21,152-vector mul_pipe/div unit testbench
├── exn_difftest.hpp     # Self-contained C++17 RV32IMAC + M/S/U + Sv32 golden ISS
├── exn_core_tb.sv       # AXI4 burst RAM & randomized channel backpressure harness
├── exn_core_main.cpp    # DiffTest simulation driver with perf counters and VCD trace
├── exn_linux_main.cpp   # 64MB C++ AXI4 burst RAM + UART/Finisher SoC & OS simulator
└── programs/            # RV32IMAC, M/S/U, Sv32, UART/PLIC, cache-torture & C benchmarks
sw/
├── dts/                 # Board Device Tree (exaon.dts)
├── rustsbi-exaon/       # Official RustSBI v0.4 M-mode firmware for Exaon Core
├── linux/               # Upstream Linux 6.6 LTS RV32IMAC Sv32 config fragment
├── rootfs/              # Dedicated BusyBox/musl initramfs workspace (submodule-ready)
└── README.md            # Firmware, DTS, Linux, and optional submodule build guide
flows/
├── verilator/           # Verilator lint, DiffTest, 64MB SoC sim, and VCD waveform flow
├── yosys/               # Yosys pure Verilog-2005 check and generic synthesis
├── openroad/            # OpenROAD-flow-scripts (ORFS) RTL-to-GDSII config & SDC
├── zebu/                # Synopsys ZeBu emulation top wrapper & UTF template
└── cocotb/              # Python-based cocotb verification scaffold
docs/
├── architecture.md      # Detailed microarchitecture, Sv32, SoC map, and benchmarks
└── assets/              # Vector SVG architecture and privilege/MMU flow diagrams
```

## Quick Start (Linux)

Requires Verilator (`>= 5.0`), a C++17 compiler, and any standard Linux RISC-V GCC (`riscv64-unknown-elf-`, `riscv32-unknown-elf-`, `riscv64-linux-gnu-`, or `riscv-none-elf-` — auto-detected by `Makefile`, including automatic `Zicsr`/`Zifencei` flag probing across GCC 10–15).

```sh
# Check local Linux toolchain & EDA versions
make doctor

# RTL & emulation lint + mul/div unit test + 12-program DiffTest + SoC UART/PLIC test
make test

# Build & run 64MB Verilator SoC simulator (4KB L1I/L1D, CLINT, PLIC, NS16550A)
make sim-linux

# Build DTB + official RustSBI firmware and boot it on Exaon Core
make sim-rustsbi

# Generate VCD waveforms (build/verilator/*_seed0.vcd)
make wave

# Yosys generic synthesis & cell statistics (build/yosys/)
make synth

# OpenROAD local preflight / full ORFS RTL-to-GDSII
make openroad-preflight
make openroad ORFS_DIR=/path/to/OpenROAD-flow-scripts PLATFORM=nangate45

# ZeBu pre-emulation lint / compile
make zebu-lint
make zebu

# cocotb smoke test
make cocotb
```

### Reproducible Linux Container (`Dockerfile`)

To reproduce the exact Ubuntu 24.04 + Verilator + Yosys + RISC-V GCC + RustSBI + FuseSoC environment on any Linux host:

```sh
docker build -t exaon-dev .
docker run --rm -it -v "$PWD":/workspace exaon-dev make test
docker run --rm -it -v "$PWD":/workspace exaon-dev make sim-rustsbi
```

Each EDA flow can also be invoked independently under `flows/<tool>/`. For RustSBI firmware, Device Tree, Linux kernel config, and optional BusyBox submodule integration, see [sw/README.md](sw/README.md).

## FuseSoC Integration

Exaon Core ships a `CAPI=2` FuseSoC manifest ([exaon_core.core](exaon_core.core), VLNV `exaon:core:exaon_core:0.2.0`) for drop-in SoC integration and EDA automation:

```sh
# Inspect core metadata and parameters
fusesoc --cores-root . core show exaon:core:exaon_core

# Run Verilator -Wall lint via FuseSoC
fusesoc --cores-root . run --target=lint exaon:core:exaon_core

# Build the 64MB SoC simulator (4KB L1I/L1D, CLINT, PLIC, NS16550A)
fusesoc --cores-root . run --target=sim_linux --build-only exaon:core:exaon_core

# Generic Yosys synthesis
fusesoc --cores-root . run --target=synth exaon:core:exaon_core
```

## Releases

Tagged releases (`v*`) automatically publish ready-to-use artifacts via GitHub Actions ([release.yml](.github/workflows/release.yml)):

- **`exaon-rtl-<tag>.tar.gz`** — Standalone pure Verilog-2005 RTL IP (`rtl/`, `exaon_core.core`, docs, Yosys synthesis stats)
- **`exaon-sim-linux-x86_64-<tag>.tar.gz`** — Pre-built Linux x86_64 `Vexn_axi4_top` simulator + official `rustsbi-exaon.bin` + `exaon.dtb` + smoke binary
- **`yosys-stat-<tag>.rpt`** & **`SHA256SUMS.txt`**

## Documentation

- [docs/architecture.md](docs/architecture.md) — Pipeline microarchitecture, Sv32 MMU, privilege/boot stack, SoC memory map, top-level parameters, module inventory, and verification/benchmark results.
- [sw/README.md](sw/README.md) — Official RustSBI firmware build, DTS compilation, and modular Linux/BusyBox rootfs workflow.

## License

Licensed under the [Apache License, Version 2.0](LICENSE).
