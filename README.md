# Exaon Core

Exaon Core is a synthesizable RV32IM scalar processor core with an AXI4 master interface, written in pure Verilog-2001/2005 (`exn_*`). It serves as the scalar compute and control core for an extensible heterogeneous SoC platform.

## Features

- **ISA**: RV32IM + Zicsr + Zifencei (Machine mode)
- **Pipeline**: 5-stage in-order pipeline (`IF -> ID -> EX -> MEM -> WB`) with EX/MEM/WB forwarding, 1-cycle pipelined I-cache fetch, and 1-cycle L1D hit completion
- **Branch Prediction**: `exn_bpu` with 32-entry BTB, 2-bit saturating BHT, and 4-entry Return Address Stack (RAS) with EX-stage verification and mispredict recovery
- **Multiply / Divide**: 3-stage pipelined 32x32 multiplier (`exn_mul_pipe`) + standalone 32-cycle restoring divider (`exn_div`)
- **Caches**: 2-way set-associative 16B-line L1 I-cache (`exn_icache`) and 2-way Write-Back / Write-Allocate L1 D-cache (`exn_dcache`) with uncached MMIO bypass and `FENCE`/`FENCE.I` dirty flush
- **System Bus & Timer**: AXI4 master top (`exn_axi4_top`) with concurrent read/write arbitration (`exn_axi_arbiter`), 4-beat INCR read/write bursts, and optional memory-mapped CLINT (`mtime` / `mtimecmp`)
- **Verification**: Built-in C++17 RV32IM+Zicsr golden ISS DiffTest checking every retired instruction and trap, plus ASM/C microbenchmarks compiled with standard RISC-V GCC
- **RTL Standard**: Pure synthesizable Verilog-2001/2005 (`rtl/`), clean under Verilator `-Wall` and Yosys

## Directory Layout

```
rtl/
├── core/        # Pipeline core, BPU, decoder, ALU, branch, mul_pipe, div, regfile, CSR
├── cache/       # 2-way I-cache and 2-way write-back D-cache
├── bus/         # Concurrent AXI4 arbiter, router, and CLINT timer
├── top/         # AXI4 master top-level wrapper (exn_axi4_top)
└── filelist.f   # Ordered synthesis & simulation filelist
tb/
├── exn_muldiv_tb.cpp    # 21,152-vector mul_pipe/div unit testbench
├── exn_difftest.hpp     # Self-contained C++17 RV32IM+Zicsr golden ISS
├── exn_core_tb.sv       # AXI4 burst RAM & randomized channel backpressure harness
├── exn_core_main.cpp    # Simulation driver with DiffTest, perf counters, and VCD trace
└── programs/            # RV32IM, exception, ASM & C microbenchmarks (riscv-gcc)
flows/
├── verilator/   # Verilator lint, DiffTest simulation, and VCD waveform flow
├── yosys/       # Yosys pure Verilog-2005 check and generic synthesis
├── openroad/    # OpenROAD-flow-scripts (ORFS) RTL-to-GDSII config & SDC
├── zebu/        # Synopsys ZeBu emulation top wrapper & UTF template
└── cocotb/      # Python-based cocotb verification scaffold
docs/
└── architecture.md      # Microarchitecture, bus interface, and benchmark notes
```

## Quick Start

Requires Verilator, a C++17 compiler, and a RISC-V bare-metal toolchain (`riscv64-unknown-elf-gcc` or `riscv32-unknown-elf-gcc`).

```sh
# RTL & emulation wrapper lint + mul/div unit test + core DiffTest regression
make test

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

Each EDA flow can also be invoked directly from its own directory under `flows/<tool>/`.

## Documentation

See [docs/architecture.md](docs/architecture.md) for pipeline structure, memory map, module parameters, and benchmark results.
