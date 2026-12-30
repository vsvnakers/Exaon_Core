# Exaon Core

[![CI](https://github.com/vsvnakers/Exaon_Core/actions/workflows/ci.yml/badge.svg)](https://github.com/vsvnakers/Exaon_Core/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![ISA](https://img.shields.io/badge/ISA-RV64IMACB%20%2B%20Sv39-0ea5e9.svg)](docs/architecture.md)
[![RTL](https://img.shields.io/badge/RTL-Verilog%20%2B%20SystemVerilog-10b981.svg)](rtl/rv64/filelist.f)
[![FuseSoC](https://img.shields.io/badge/FuseSoC-CAPI%3D2-8b5cf6.svg)](exaon_core.core)

**RV64 is the primary development target on `dev`.** The default P4 core is an eight-stage, in-order dual-issue processor. Its [RV64 system](flows/rv64/README.md) runs OpenSBI and Linux 6.6 with Sv39, M/S/U modes, 16 PMP entries, two 16 KiB L1 caches and a 64-bit AXI4 master. The second slot executes independent integer operations and conditional branches.

[Exaon Quasar X1](flows/x1/README.md) is the experimental RV64 out-of-order core. **P19 is a functional baseline on `dev`.** The two- and eight-wide system profiles boot Linux 6.6 and run an LP64D userspace program. P4 remains the default Linux core.

| What to check | Reproduce from the repository root |
|---|---|
| Bare-metal recovery, atomics and floating point | `make test-x1 test-x1-fd SEEDS=128` |
| [Integer IPC](flows/x1/p19-system.csv) and [FP kernels](flows/x1/p17-extensions.csv) | `make bench-x1 bench-x1-fd bench-x1-system` |
| [AXI, PMP, Sv39 and interrupts](flows/x1/README.md#系统接口与复现) | `make test-x1-system` |
| [Eight-wide Linux boot](flows/x1/p19-boot.csv) | After `make compare-deps` and `make linux64-image RV64_GC=1`, run `make test-x1-linux X1_FD=1 X1_WIDE=1` |

The system profiles use an ordered LSU. See the [matched eight-wide configurations](flows/x1/README.md#相同整数镜像下的系统核性能). The [two-wide timing experiment](flows/x1/README.md#p19-后端实验) excludes F/D and peripherals. It reached an estimated 82.20 MHz after timing repair and missed the 250 MHz target. Eight-wide whole-core timing remains open.

The [Verilog core](rtl/rv64/filelist.f) supports RV64IMAC, Zicsr, Zifencei and optional Zba/Zbb/Zbs. The [SystemVerilog floating-point configuration](rtl/rv64/fd.f) adds F/D and Zcd for LP64D. The optional [cache hierarchy](rtl/rv64/exn_cluster64.sv) adds a private 256 KiB L2, a shared 2 MiB L3 and a read-only device port. See [RV64 performance and physical measurements](flows/rv64/perf/README.md) for the exact configurations.

```sh
make docker-rv64                     # integer, privilege and cache tests
make compare-deps                    # pinned dependencies including CVFPU
make docker-rv64-gc                  # hard-float calling convention
make linux64-image RV64_GC=1
make docker-test-linux64 RV64_GC=1
```

[Core snapshots and dev workflow](docs/versions.md) · [中文上手与优化指南](docs/guide-zh.md) · [Pipeline and hazards](docs/architecture.md) · [Front end vs P1](flows/compare/HYBRID.md) · [P1 measurements](flows/compare/EIGHT.md) · [Earlier results](flows/compare/RESULTS.md) · [Compiler setup](flows/verilator/README.md)

## RV32 compatibility

RV32 is maintained for existing integrations. Its [frozen release](docs/versions.md), FPGA wrapper, graphics and experimental vector unit remain available. The following hardware diagrams and integration examples describe RV32. The RV64 build commands and bus requirements are in the [RV64 guide](flows/rv64/README.md).

The eight-stage core can retire two instructions in order. The older slot handles any supported instruction. The younger slot accepts independent integer operations or a conditional branch. Software uses the standard RV32 ILP32 ABI. Zba/Zbb is an optional build configuration.

![Exaon Core SoC & Microarchitecture](docs/assets/exaon_soc_architecture.svg)

The optional [RV32 vector prototype](docs/vector.md) targets Zve32x integer instructions with four lanes, 128-bit registers, a one-entry scoreboard and word merging for contiguous loads and stores. It defaults off and does not advertise V or Zve32x. Run `make docker-int8` to reproduce [integer inference kernels and two-way L3 tests](flows/int8/README.md) in a standalone Ubuntu + LLVM 18 image.

## FPGA integration

The optional [FPGA wrapper](flows/fpga/README.md) exposes a DDR AXI4 master, separate AXI4-Lite masters for a PCIe bridge and peripherals, and fixed-rate 8N1 UART pins. Supply the board clock, DDR and PCIe IP, clock converters and pin constraints. Run `make test-fpga` to simulate the buses and serial echo, or `make fpga-hello` to build a minimal boot image.

## Heterogeneous SoC and graphics demo

The optional [SystemVerilog wrapper](flows/soc/README.md) adds a 4×2 AXI interconnect, DMA, 64 KiB of shared SRAM and configurable L2 and system caches. The wrapper defaults to 8 KiB per L1. Its local double-buffered display and 2D engine leave the compute GPU and NPU ports available for external masters. Run `make test-soc` for correctness and `make bench-soc` for the contention study.

[Star Ferry](sw/linux/demo/README.md) runs as a Linux 6.6 userspace program on the simulated RV32 CPU. With the prerequisites installed, run `make linux-image`, then `make linux-demo` for a four-frame check or `make play` for keyboard control. Run `make bench-video` for [software versus 2D GPU performance](flows/video/README.md) and `make test-warp` for the experimental 32-lane load coalescer.

## Key Features

- **ISA & Privilege**: **RV32IMAC + Zicsr + Zifencei** with **M/S/U privilege modes**, trap delegation (`medeleg`/`mideleg`), full Supervisor CSRs (`sstatus`/`sie`/`sip`/`stvec`/`sscratch`/`sepc`/`scause`/`stval`/`satp`), PMP (`pmpcfg0`/`pmpaddr0..3`), `SRET`, `SFENCE.VMA`, `WFI`, and 64-bit `mcycle`/`minstret`/`time` counters
- **8-Stage Pipeline**: In-order `IF -> PD -> ID -> EX -> MEM -> MR -> WB -> COMMIT` pipeline with full EX/MEM/MR/WB forwarding, 8-halfword `exn_ifetch` prefetch queue + RV32C 16-bit decompressor (`exn_rvc_dec`), and atomic `LR.W`/`SC.W`/`AMO*.W` RMW execution (`exn_amo_alu`)
- **Branch Prediction**: `exn_bpu` with a 256-entry tagged direction table, 32-entry local history predictor, 32-entry indirect BTB, 4-entry RAS, and same-cycle predicted-taken fetch redirect
- **Multiply / Divide**: A stage-indexed scoreboard tracks pending writes. The core accepts independent multiplies on consecutive cycles and forwards load and multiply results from MR to EX. Division uses a blocking 16-iteration radix-4 divider.
- **Sv32 MMU**: `exn_mmu` with 16-entry fully-associative ITLB and 16-entry DTLB, 0-cycle hit pass-through, 4KB/4MB megapage 2-level hardware PTW walking coherently through L1D, and `SUM`/`MXR`/`MPRV`/`A`/`D` checks
- **Caches**: 2-way set-associative 16B-line L1 I-cache (`exn_icache`) with store snooping and 2-way Write-Back / Write-Allocate L1 D-cache (`exn_dcache`) with uncached MMIO bypass and `FENCE`/`FENCE.I` dirty flush
- **SoC Peripherals & Bus**: AXI4 master top (`exn_axi4_top`) with concurrent read/write arbitration (`exn_axi_arbiter`), 4-beat INCR bursts, and optional integrated `exn_clint` (`msip`/`mtime`/`mtimecmp`), `exn_plic` (M/S contexts), and `exn_uart16550` (NS16550A with 16B RX FIFO)
- **Software & Firmware**: Official **RustSBI (`rustsbi 0.4`)** board firmware (`sw/rustsbi-exaon`) verified booting and handing off to S-mode on the 64MB Verilator SoC harness, plus board DTS (`sw/dts/exaon.dts`), Linux 6.6 LTS RV32 Kconfig fragment (`sw/linux/`), and a dedicated submodule-ready rootfs workspace (`sw/rootfs/`)
- **Verification & EDA**: Built-in C++17 RV32IMAC+Sv32 golden ISS DiffTest checking every retired instruction and trap across 15 directed tests and benchmarks, 29,344-vector mul/div unit tests, and modular Verilator, Yosys, OpenROAD, ZeBu, and cocotb flows

## Directory Layout

```text
rtl/
├── core/        # 8-stage core, ifetch, rvc_dec, bpu, decoder, ALU, amo_alu, mul_pipe, div, CSR
├── mmu/         # Sv32 MMU with 16-entry ITLB/DTLB and L1D-coherent hardware PTW (exn_mmu)
├── cache/       # Banked L1I, write-back L1D and single-port SRAM for L1I and optional L2
├── bus/         # Concurrent AXI4 arbiter, router, CLINT, SiFive PLIC, and NS16550A UART
├── top/         # AXI4 master top-level wrapper (exn_axi4_top)
└── filelist.f   # Ordered synthesis & simulation filelist (25 Verilog-2005 modules)
tb/
├── exn_muldiv_tb.cpp    # 29,344-vector mul_pipe/div unit testbench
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
├── compare/             # Matched RV32 benchmarks and cache sweeps
├── verilator/           # Verilator lint, DiffTest, 64MB SoC sim, and VCD waveform flow
├── yosys/               # Yosys pure Verilog-2005 check and generic synthesis
├── openroad/            # OpenROAD-flow-scripts (ORFS) RTL-to-GDSII config & SDC
├── zebu/                # Synopsys ZeBu emulation top wrapper & UTF template
└── cocotb/              # Python-based cocotb verification scaffold
docs/
├── guide-zh.md          # Chinese guide to verification and performance
├── architecture.md      # Detailed microarchitecture, Sv32, SoC map, and benchmarks
└── assets/              # Vector SVG architecture and privilege/MMU flow diagrams
```

## Quick Start (macOS and Linux)

The simulation flow needs Verilator 5+, a C++17 compiler, Make, Python 3.8+ and a RISC-V cross toolchain. On Linux install `gcc-riscv64-unknown-elf` and matching binutils. On macOS use Homebrew LLVM and LLD with Xcode Command Line Tools. An existing Rust toolchain can supply the linker if `ld.lld` is absent from PATH.

```sh
# Prefer detected RISC-V GCC, fall back to LLVM. Override with TOOLCHAIN=llvm or gcc.
make doctor

# RTL & emulation lint + predictor and mul/div unit tests + 15-program DiffTest + SoC UART/PLIC test
make test
make test-vector bench-vector TOOLCHAIN=llvm  # optional vector unit
make test-zb  # optional Zba/Zbb and disabled-extension traps

# Cache unit tests require Icarus Verilog. L2 is disabled by default.
make test-cache test-l2
make check-banks  # Yosys memory inference before technology mapping
make test-core L2_INDEX_BITS=11
# After make compare, use python3 flows/compare/l2.py for the latency sweep.

# Export checked performance data for 512 B and 4 KiB D-cache
make bench DCACHE_BITS="4 7" SEEDS=0

# Build & run 64MB Verilator SoC simulator (4KB L1I/L1D, CLINT, PLIC, NS16550A)
make sim-linux

# Build DTB + official RustSBI firmware and boot it on Exaon Core
make sim-rustsbi

# Generate VCD waveforms (build/verilator/*_seed0.vcd)
make wave

# Yosys generic synthesis & cell statistics (build/yosys/)
make synth

# Docker benchmark configuration through clock tree synthesis
bash flows/openroad/measure.sh

# OpenROAD local preflight / full ORFS RTL-to-GDSII
make openroad-preflight
make openroad ORFS_DIR=/path/to/OpenROAD-flow-scripts PLATFORM=nangate45

# ZeBu pre-emulation lint / compile
make zebu-lint
make zebu

# cocotb smoke test
make cocotb
```

See the [Verilator guide](flows/verilator/README.md) for setup, counter definitions, cache sweeps and CVA6 comparison conventions.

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

# Lint the RV64 CPU, SoC and cache hierarchy
fusesoc --cores-root . run --target=lint_rv64 exaon:core:exaon_core
fusesoc --cores-root . run --target=lint_soc64 exaon:core:exaon_core
fusesoc --cores-root . run --target=lint_cluster64 exaon:core:exaon_core

# Keep default, lint, sim_linux and synth for RV32 compatibility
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

- [中文指南](docs/guide-zh.md) — 工具链、回归测试、性能对比和 SRAM Bank 拆分结果。
- [docs/architecture.md](docs/architecture.md) — Pipeline microarchitecture, Sv32 MMU, privilege/boot stack, SoC memory map, top-level parameters, module inventory, and verification/benchmark results.
- [sw/README.md](sw/README.md) — Official RustSBI firmware build, DTS compilation, and modular Linux/BusyBox rootfs workflow.

## RV32 comparison with CVA6

Run `make compare` for paired CoreMark and Embench-IoT simulations. A normal Git clone is enough. This target initializes pinned Git submodules under `third_party/` on demand. Use `make compare-deps peers-deps` to fetch all seven upstream projects ahead of time. Basic RTL tests need none of them. See the [measurement guide and baseline](flows/compare/README.md) for setup, timing boundaries and limitations.

## Dual issue

The older slot supports the full ISA. The younger slot executes integer ALU instructions and conditional branches. Both slots optionally support Zba and Zbb with `-DEXN_ZBA_ZBB`. See the [cycle, area and timing measurements](flows/compare/HYBRID.md).

Run `make pairing` to profile both retirement slots and replay adjacent instruction pairs against the archived scalar timeline. See the [model, constraints and measured baseline](flows/pairing/README.md). This target uses the optional comparison dependencies.

## License

Licensed under the [Apache License, Version 2.0](LICENSE).
