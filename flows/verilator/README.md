# Verilator Flow

Cycle-accurate RTL lint, C++/SystemVerilog DiffTest simulation, 64MB SoC/Linux simulation, and VCD waveform capture.

## Compiler profiles

From the repository root, choose one compiler per build. Both use the ILP32 ABI and freestanding linking. `make doctor` probes assembly, linking and objcopy. `make test` also checks the generated programs against the ISS.

```sh
make doctor test TOOLCHAIN=gcc CROSS_COMPILE=riscv64-unknown-elf-
make doctor test TOOLCHAIN=llvm
make test-zb TOOLCHAIN=llvm
```

GCC needs a matching objcopy and RV32 ILP32 support. A 64-bit tool prefix is fine if the toolchain accepts this target. For LLVM set `LLVM_BIN` to the directory containing clang and llvm-objcopy. Set `LLD` to override linker discovery. Use a new `BUILD_DIR` when changing compiler versions. The comparison suite separately requires a newlib multilib GCC selected by `RV_PREFIX`.

`make test-zb` builds the C tests with `-march=rv32imac_zicsr_zifencei_zba_zbb`. The extension assembly selects instructions locally. The default core regression uses the base ISA. The enabled programs live in `programs/<toolchain>_zb_c` and have a separate simulator.

## Targets

```sh
# Full lint + muldiv unit test + 15-program DiffTest core regression
make -C flows/verilator

# Lint only (-Wall)
make -C flows/verilator lint

# Build & run 64MB AXI4 SoC simulator (4KB L1I/L1D, CLINT, PLIC, NS16550A UART)
make -C flows/verilator sim-linux

# Run core regression with VCD waveform capture (build/verilator/*_seed0.vcd)
make -C flows/verilator wave

# Custom seed or toolchain override
make -C flows/verilator sim-core SEEDS="0 13" VERILATOR=/path/to/verilator
```

Outputs are written under `build/verilator/`.

## Local setup

Run the following commands at the repository root. On macOS install Xcode Command Line Tools, then use Homebrew if these tools are missing.

```sh
brew install verilator llvm lld python
make doctor TOOLCHAIN=llvm
make test TOOLCHAIN=llvm
```

On Ubuntu with Make, Python 3 and Verilator installed, use `gcc-riscv64-unknown-elf` and `binutils-riscv64-unknown-elf`. The default selection prefers RISC-V GCC. Override the prefix with `CROSS_COMPILE=riscv64-unknown-elf-`. LLVM supports `LLVM_BIN=/path/to/bin` and `LLD=/path/to/ld.lld`. The doctor target checks assembly, linking and binary conversion. The loader uses little-endian 32-bit words and pads a partial final word with zeros.

## Regression and benchmarks

```sh
make test
make test-core PROGS=test_fence DCACHE_INDEX_BITS=7
make bench
make bench BUILD_DIR=build/pair DCACHE_BITS="4 7" SEEDS="0 42" PROGS="bench_real_suite bench_muldiv"
```

The separate `dual` field counts commits in the younger slot and is excluded from cycle buckets.

The default sweep runs 15 programs with seeds 0, 1, 7 and 42 for each D-cache index width from 4 to 8. Capacity is 32 × 2^width bytes. The I-cache stays at 512 B. Seed 0 disables randomized AXI backpressure. Other seeds exercise the same slave model with channel stalls.

Find the CSV and per-width logs under `build/verilator/bench/<toolchain>/` and the ELF, binary and hex files under `build/verilator/programs/<toolchain>/`. Each successful sweep replaces the CSV. Choose a fresh `BUILD_DIR` when changing compiler versions, flags or revisions. Keep the CSV and images outside the build tree before running `make clean`.

The scoreboard test requires consecutive multiply launches and a WB-to-EX load bypass. It exercises both operands, signed and unsigned loads, WAW priority, x0, multiply variants, divide, stores and redirects. The Sv32 test places a dependent multiply immediately after a faulting load. Every run checks the multiplier completion against the WB instruction and late operands against the WB destination. The extra event counts `mul_pairs` and `load_bypasses` are independent of the cycle buckets.

The fence test exercises consecutive FENCE and FENCE.I instructions with clean and dirty lines. It checks RAM on completion, including the last set of the cache, and expects three AXI write transactions. Every program checks that scan starts and completions match retired fences. The smoke program also executes modified instructions after FENCE.I.

## Counter definitions

The core harness samples once per rising edge after reset through retirement of the terminating EBREAK. IPC is retired instructions divided by cycles. The following mutually exclusive buckets classify each cycle in priority order. They describe issue activity, so a stalled cycle can still retire an older instruction. These are simulation measurements and add no hardware CSRs.

| CSV field | First matching condition |
|---|---|
| issued | Cycles with one or two instructions advancing into EX |
| redirect | Redirect, trap or interrupt |
| mem_wait | MEM cannot advance, including AMO or translation waits |
| muldiv_wait | EX waits for division or ID needs the multiply result currently in EX |
| fence_wait | D-cache flush requested or acknowledged |
| raw_wait | Valid ID instruction waits for an unavailable operand |
| control_wait | Fetch held or remaining blocked ID instruction |
| id_empty | ID empty with no higher-priority condition |

The exporter checks the cycle sum, DiffTest status and expected program/seed pairs. Cache totals count the corresponding hit and miss pulses. Branch totals include jumps. AXI writes count AW handshakes, independent of burst length. Flushes count completion pulses. A low-priority bucket can undercount overlapping activity.

## Comparing with CVA6

Start with seed 0 and the same RV32 binary. Check the binary SHA-256 in the CSV, load address and reset PC (0x80000000), ISA extensions, memory latency, cache sizes, cold start and EBREAK convention. Use a fresh build directory and record the revision and configuration of each core. Compare cycles and retired instructions before comparing IPC. Model backpressure separately, since equal random seeds alone do not guarantee matching bus timing. The issue buckets describe Exaon internals and require separate mapping for another pipeline.

The current runner targets Exaon. A CVA6 adapter must supply equivalent loading, termination and measurement boundaries. Exclude platform-specific interrupt and MMIO tests until both harnesses expose the same devices.

## Additional unit and ISA tests

From the repository root, `make test-bpu` checks direct targets, cold direction, tag collisions, training, return prediction and flushing. It runs as part of `make test`. Use `make test-zb` to exhaust the standalone decode inputs, check 1,736,704 operand cases and check disabled-extension traps, then rerun the suite with `EXN_ZBA_ZBB` enabled and compare the extension instructions against the C++ reference model.

Run `make test-cache` from the repository root with Icarus Verilog installed. The standalone bench drives every line offset, inter-beat gaps, stalled fetch responses, error beats, invalidations, flushes and partial stores. It checks 48 instruction fills and 40 data fills. This test is separate from the Verilator-only default.
