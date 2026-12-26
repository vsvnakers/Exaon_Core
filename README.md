# Exaon Core

Exaon Core is a compact, synthesizable RV32IM scalar processor core with an AXI4 master interface, written in pure Verilog-2001/2005 (`exn_*`). It serves as the scalar compute and control core for an extensible heterogeneous SoC platform.

## Features

- **ISA**: RV32IM + Zicsr + Zifencei (Machine mode)
- **Pipeline**: 5-stage in-order pipeline (`IF -> ID -> EX -> MEM -> WB`) with EX/MEM/WB forwarding and load-use hazard interlocking
- **Multiply / Divide**: Shared iterative unit (16-cycle 2-bit/cycle multiplier, 32-cycle restoring divider)
- **Instruction Cache**: Parameterizable direct-mapped I-cache with optional 4-beat AXI4 INCR burst fill, store-line snooping, and `FENCE.I` invalidation
- **System Bus & Timer**: AXI4 master top (`exn_axi4_top`) with internal IFU/LSU arbitration and optional memory-mapped CLINT (`mtime` / `mtimecmp`)
- **RTL Standard**: Pure synthesizable Verilog-2001/2005 (`rtl/`), clean under Verilator `-Wall` and Yosys

## Directory Layout

```
rtl/
├── core/        # Pipeline core, decoder, ALU, branch, muldiv, regfile, CSR
├── cache/       # Direct-mapped instruction cache
├── bus/         # AXI4 arbiter, router, and CLINT timer
├── top/         # AXI4 master top-level wrapper (exn_axi4_top)
└── filelist.f   # Ordered synthesis & simulation filelist
tb/
├── exn_muldiv_tb.cpp    # Iterative mul/div unit testbench
├── exn_core_tb.sv       # AXI4 RAM & random backpressure core harness
├── exn_core_main.cpp    # Simulation driver (supports optional VCD trace)
└── programs/            # Self-checking RV32IM and exception assembly tests
flows/
├── verilator/   # Verilator lint, simulation, and VCD waveform flow
├── yosys/       # Yosys pure Verilog-2005 check and generic synthesis
├── openroad/    # OpenROAD-flow-scripts (ORFS) RTL-to-GDSII config & SDC
├── zebu/        # Synopsys ZeBu emulation top wrapper & UTF template
└── cocotb/      # Python-based cocotb verification scaffold
docs/
└── architecture.md      # Microarchitecture and bus interface notes
```

## Quick Start

Requires Verilator and a RISC-V bare-metal toolchain (`riscv64-unknown-elf-gcc` or `riscv32-unknown-elf-gcc`).

```sh
# RTL & emulation wrapper lint + mul/div unit test + core regression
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

See [docs/architecture.md](docs/architecture.md) for pipeline structure, memory map, and module parameters.
