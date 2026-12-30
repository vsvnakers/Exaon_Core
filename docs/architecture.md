# Exaon Core Architecture

## 1. System & Microarchitecture Overview

The [P4 RV64 core](../flows/rv64/README.md) remains the default system design. Its IF, PD, ID, EX, MEM, MR, WB and COMMIT stages retire up to two instructions per cycle in order. The first slot handles memory, multiply/divide and system operations. Both slots support integer ALU operations, including optional Zba/Zbb/Zbs. The second slot can resolve a conditional branch. A 16-entry fetch target queue tracks predictions until retirement. The predictor has a 128-entry BTB, two tagged history tables and an eight-entry return stack.

| Configuration | Integration contract |
|---|---|
| `exn_core64` | A sliding 64-bit fetch window for integer differential testing |
| `exn_axi64` | Sv39, 16 PMP regions, single-hart atomics, two-way 16 KiB I/D caches, four buffered stores, 64-bit AXI4 with eight-beat WRAP refills |
| `exn_soc64` | Adds CLINT, PLIC and 16550 UART. External ROM and RAM supply the Linux image. |
| `EXN_RV64_FD` | CVFPU, 32 floating-point registers and F/D including compressed double loads and stores |
| `exn_cluster64` | Wraps the AXI core with L2 and L3, four miss records and a shared read-only line port. External line reads use eight-beat INCR. |

The [performance report](../flows/rv64/perf/README.md) separates same-clock IPC from physical timing. The [integration guide](../flows/rv64/README.md) covers reset, protection, bus errors and LP64D boot.

### Exaon Quasar RV64 out-of-order core

[Exaon Quasar](../flows/x1/README.md) is an experimental RV64 CPU microarchitecture. X1, its first implementation, has separate bare-metal and Linux profiles. Both support RV64IMAC, Zba/Zbb/Zbs and optional F/D and Zcd. The diagram shows the eight-wide bare-metal profile. The [X1 file list](../rtl/x1/filelist.f) defines the core, which reuses the existing RV64 integer lane, compressed decoder and divider. The four-wide configuration uses a 64-entry ROB. The six- and eight-wide configurations use a 256-entry ROB and a 256-entry physical register file.

```mermaid
flowchart LR
  I[64 KiB I-cache] --> F[Fetch and expand RVC]
  F --> Q[64 fetch groups]
  Q --> R[Rename and checkpoint]
  R --> B[Banked ROB backing records]
  B --> W[Head window and completion state]
  R -->|Direct insertion| W
  W --> S[Class limits and cluster selection]
  S --> RR[Register read, 16 banks of 2R1W]
  RR --> E[Integer lanes and mul/div]
  RR -->|Next set| D[64 KiB synchronous D-cache]
  RR --> L[Address and store forwarding]
  RR -->|Isolated ROB head| X[Atomics and serial FP]
  W --> FQ[FP rename and issue]
  FQ --> FP[Pipelined CVFPU]
  FP -->|Tag and result| FQ
  FP -->|Result and flags| C
  L -->|FP load| FQ
  X -->|Load port 0| D
  X -->|Ordered writes| A
  X --> C
  RR -->|Retry| W
  E -->|Result bypass| RR
  D -->|Validate or retry| L
  D --> M[16 shared miss records]
  I --> M
  M --> A[AXI RAM or L2 and shared L3]
  E --> C[In-order ROB commit]
  L --> C
  C -->|Irrevocable store| A
  C -->|Trap or load replay| R
  RR -->|Early conditional redirect| F
  E -->|Checkpoint recovery| R
```

The eight-wide ROB keeps immutable rename records in eight 1R1W Banks. Its oldest 48 entries form the active window. Completion, exception, forwarding and replay state live only in that window. Absolute slot IDs identify in-flight results as the window advances. Only a branch in EX restores the speculative map. An accepted conditional branch can redirect fetch from RR one cycle earlier.

A physical register Bank has two reads, one write and a one-entry buffer for a second result. An extra result bypasses immediately and drains on the next edge. EX and multiply returns reserve separate cycles. A blocked divider retains its result. A failed wakeup or port request leaves the consumer eligible for retry.

Both L1 data arrays use synchronous single-port memories. Fetch looks ahead one set and RR launches the data read. EX checks the address, port availability and byte forwarding. A store can launch as its entire older prefix retires. AW and W are held independently until accepted. Retirement still requires a successful B response. A fault or ordering violation restores the committed map. The [head execution unit](../rtl/x1/x1_serial.sv) implements LR/SC and all nine AMO operations in W and D widths. It drains earlier requests for every aq/rl combination, prevents younger issue and defers interrupts until the operation completes. The reservation matches the physical address and width. SC consumes it. Successful overlapping writes and trap recovery clear it. Only one hart may write RAM. The bare-metal shared cache exposes a read-only device port. Neither profile implements inter-master exclusion.

With `X1_FD=1`, the [FP issue window](../rtl/x1/x1_fp_queue.sv) renames destinations using ROB tags. Ready add, subtract, multiply and fused operations can use the pipelined [CVFPU](../rtl/rv64/exn_fp64.sv). Consumers can use a returning result before retirement. The committed 32 × 64-bit FP file, flags and FS state change only at retirement. Division, square root, conversions and comparisons still serialize. Enable mstatus.FS before using FP instructions or CSRs.

The [system CPU](../rtl/x1/x1_axi64.sv) uses a single ordered LSU, 16 KiB per L1, a shared 32-entry [Sv39 TLB and walker](../rtl/x1/x1_mmu.sv) and the P4 privilege block. Instruction and data accesses use PMP. A missing A or D bit raises a page fault when the access requires it. The two-wide and eight-wide configurations share the same memory path. In contrast, the bare-metal profile uses physical addresses and speculative integer and FP loads.

Define `EXN_X1_SYSTEM` to select this CPU in [exn_soc64](../rtl/rv64/exn_soc64.v). The SoC provides a UART byte stream, CLINT and PLIC. The board supplies a boot ROM and RAM over AXI. Concurrent DMA writes require additional coherence and reservation support. See the [Quasar results and integration notes](../flows/x1/README.md) for the benchmark profiles and the scope of physical measurements. P4 remains the default Linux reference. P19 reached LP64D Linux userspace on both X1 system profiles. The two-wide integer system CPU missed 4 ns after clock-tree synthesis and timing repair. Its limiting path runs from the fetch PC to the I-cache SRAM address. [Timing data](../flows/x1/p19-timing.csv) and [system workloads](../flows/x1/p19-system.csv) distinguish this profile from the eight-wide throughput benchmark.

### RV32 compatibility

The remaining pipeline and SoC diagrams describe the maintained RV32 implementation.

Exaon Core (`exn_axi4_top`) integrates an 8-stage in-order **RV32IMAC + Zicsr + Zifencei** processor (`exn_core`), a 2-level **Sv32 MMU** (`exn_mmu`), 2-way set-associative **L1 I/D caches**, a concurrent read/write **AXI4 master interface**, and optional internal Linux-capable SoC peripherals (**CLINT**, **SiFive PLIC**, **NS16550A UART**).

The optional [SystemVerilog SoC](../flows/soc/README.md) wraps this CPU in `exn_soc` with four requesters, two memory targets, a DMA engine and independent cache parameters. The wrapper defaults to 8 KiB each for instructions and data. Its CPU-local [display controller and 2D engine](../flows/video/README.md) drive the [Linux game](../sw/linux/demo/README.md). The independent GPU master can host an experimental load coalescer. The standalone CPU benchmark keeps its 4 KiB baseline.

![Exaon Core SoC & Microarchitecture](assets/exaon_soc_architecture.svg)

For an independent CPU on an FPGA, see [board interfaces and boot](../flows/fpga/README.md). The [front-end comparison](../flows/compare/HYBRID.md) uses the CPU without the board wrapper.

The optional [integer vector experiment](vector.md) adds four lanes and a 32 × 128-bit register file. A one-entry scoreboard lets same-width integer arithmetic release EX while the vector unit finishes up to four groups. Stores and reductions may consume completed groups early. Vector memory holds EX, shares the scalar MMU and L1D, and merges fully active aligned RAM accesses into 32-bit words. The default build keeps the scalar ISA. See [vector validation](../flows/zve/README.md) for QEMU and ACT4. See [integer kernels](../flows/int8/README.md) for widening, reductions, fixed-point rounding and the optional CUSTOM-0 dot product. Set `SLC_TWO_WAY=1` on `exn_soc` for a second shared L3 way. With `SLC_BITS=14` this gives 512 KiB total.

## 2. Pipeline Stages & Execution

| Stage | Key Modules | Responsibilities |
| :--- | :--- | :--- |
| **IF** | `exn_ifetch`, `exn_rvc_dec`, `exn_bpu` | Fetches up to two adjacent 32-bit words within a cache line from `exn_icache` via `exn_mmu` into an 8-halfword prefetch queue, supporting 16-bit RV32C compressed instructions and word-spanning 32-bit instructions. Queries halfword-indexed `exn_bpu` (32-entry indirect BTB / 256-entry BHT / 32 local predictors / 4-RAS) with same-cycle taken-branch fast-redirect. |
| **PD** | `exn_core` | Buffers up to two instructions, preserves fetch faults in the older slot and predecodes legality, serialization and source usage for ID. |
| **ID** | `exn_regfile`, `exn_imm_gen` | Reads `x1..x31` (`x0` hardwired zero), resolves full EX/MEM/MR/WB operand forwarding, and interlocks on load-use, atomic RMW, or multi-cycle M-extension hazards. |
| **EX** | `exn_decoder`, `exn_alu`, `exn_branch`, `exn_mul_pipe`, `exn_div`, `exn_csr` | Decodes RV32IMAC + system operations, executes integer ALU and branch resolution (training/correcting `exn_bpu`), runs flushable 3-stage pipelined multiply (`exn_mul_pipe`) or 16-iteration radix-4 divide (`exn_div`), and executes M/S/U CSR read-modify-write and privilege checks. |
| **MEM** | `exn_amo_alu`, `exn_mmu`, `exn_dcache` | Performs byte/halfword/word alignment, store-strobe generation, 2-phase atomic RMW (`LR.W`/`SC.W`/`AMO*.W`), Sv32 data address translation (0-cycle DTLB hit), synchronous L1D bank access, L1I store snooping, and precise Load/Store/AMO page-fault reporting. |
| **MR** | `exn_core`, `exn_dcache` | Selects the returning load word, aligns and extends it, and forwards load or multiply results to dependent EX operands. |
| **WB** | `exn_core` | Registers both results for forwarding and ordered commit. |
| **COMMIT** | `exn_core`, `exn_regfile`, `exn_csr` | Writes up to two GPRs, increments minstret by 0, 1 or 2 and emits ordered `retire_*` then `retire2_*` records. |

### Fetch and execution changes

A two-entry fall-through buffer absorbs decoded instructions from IF when PD stalls. Its registered occupancy controls fetch acceptance, breaking the combinational path from MEM stalls to fetch advancement. A pending fetch reserves up to four halfwords. Redirects discard older fetch responses and clear buffered wrong-path instructions. Interrupt restart uses the oldest pending PC.

The base conditional predictor uses 256 two-bit counters, indexed by XOR of halfword PC bits 7:0 and 15:8. A five-bit partial tag filters conflicting entries. A miss predicts backward branches taken and forward branches not taken. Allocation occurs when that static direction is wrong. A 32-entry component with eight-bit tags learns two bits of local history and four two-bit direction counters per entry. EX allocates on a base error, trains a two-bit chooser on disagreement and caches the next direction for both fetch ports.

Conditional branches and JAL always compute the target from the instruction. For the second slot a carry-save step combines the first PC, its instruction length and the second displacement in halfwords, in parallel with the adjacent PC lookup. Only JALR uses the separate 32-entry full-tag indirect BTB, indexed by halfword bits 4:0 XOR 11:7. Returns prefer pending ID and EX call addresses, then the four-entry return stack. EX checks both direction and target. Flushing clears all predictor valid arrays and the stack.

When a predicted redirect is accepted immediately, IF saves the aligned target and a pending word increment. The following cycle selects the appropriate sequential candidate after accounting for a one- or two-word response. This keeps the increment off the same-cycle predicted target path. A stalled redirect retries the target itself. A higher-priority redirect cancels any stale response.

I-cache hits update LRU from registered response metadata on acceptance. A simultaneous miss to the same set sees the forwarded choice. A held refill does not update LRU again.

The I-cache registers data from both ways and selects the matching way in the response stage. Word offsets 0, 1 and 2 return a pair. Offset 3 returns one word so no pair crosses a cache line or a translation boundary. For a four-beat fill, the first pair can restart fetch on the second or third beat. During the tail, fetch may hit the other way or join an upcoming pair in the same line. A failed tail, matching store invalidation or flush prevents installation. A pair already delivered successfully is never replayed.

An ordinary cacheable load can restart on its requested beat if no error has occurred. During the tail another load can hit the other way or consume the returning word of the same line. A late error prevents installation and sets the sticky bus fault without replaying the completed load. Stores, page walks, atomic operations and uncached accesses wait for the tail. Each L1 tracks one line in a miss status holding register (MSHR). A second independent miss waits and the AXI master still has one outstanding read.

The divider produces two quotient bits per iteration by testing three multiples of the absolute divisor. EX remains blocked during division. Define `EXN_ZBA_ZBB` to enable shift-add and basic bit manipulation in both ALU slots. The option defaults off. See the [Zba](https://github.com/riscv/riscv-opcodes/blob/master/extensions/rv_zba), [Zbb](https://github.com/riscv/riscv-opcodes/blob/master/extensions/rv_zbb) and [RV32-specific](https://github.com/riscv/riscv-opcodes/blob/master/extensions/rv32_zbb) encodings.

### Hazard, Coherence & Exception Handling

- **Scoreboard and forwarding** — ID considers two consecutive instructions and compacts the queue after a single issue. The older slot accepts any instruction alone. Integer ALU operations, loads, stores and multiplies may pair with a younger ALU operation or conditional branch. A same-pair RAW or WAW forces single issue. WAR is safe with four reads before the two commit writes. A conditional branch predicted to fall through can lead an ALU operation. A redirect cancels the younger result. Only one branch can resolve in EX. Both slots move together through MEM and an older fault cancels both.
- **Operand selection** — The EX, MEM, MR and WB valid bits and destination tags form a stage-indexed scoreboard. Each source selects its youngest writer, even if an older value is already available. Writes to x0 create no dependency. Commit writes bypass to all four reads.
- **Late operands** — An immediate consumer of a multiply or L1 load hit waits one cycle. Once MEM confirms transfer, ID can issue the consumer with a late operand select. In the following cycle EX reads the final value from MR. All four sources can use this path. A held EX captures the value before MR moves on. Misses, incomplete atomics and page faults cannot release an operand prematurely.
- **Multiplier** — Only an accepted EX transfer launches a multiply. Partial products and reduction advance alongside MEM and MR. WB captures the product in the older slot. An independent multiply may start every cycle. The standalone multiplier retains its registered output. Division still holds EX for the iterative operation. The fixed alignment relies on multiply instructions always crossing MEM in one cycle.
- **Atomic Operations (RV32A)**: `LR.W` sets a word-aligned reservation register; `SC.W` checks and clears the reservation (returning `0` on success, `1` on failure); any non-matching store or trap clears the reservation. `AMO*.W` executes a 2-phase read-modify-write in MEM through `exn_amo_alu`.
- **Cache Coherence (`FENCE` / `FENCE.I`)**: Both `FENCE` and `FENCE.I` clean dirty lines in `exn_dcache` to backing memory. `FENCE.I` additionally invalidates clean D-cache lines, the optional CPU read cache and `exn_icache`, flushes `exn_bpu`, and resets the `exn_ifetch` prefetch queue. Normal stores snoop `exn_icache` automatically.
- **Precise Traps & Privilege Delegation**: `SYSTEM` (`ECALL`, `EBREAK`, `MRET`, `SRET`, `SFENCE.VMA`, `WFI`, CSR ops) and `FENCE*` serialize cleanly. Exceptions (`0, 2, 3, 4, 6, 8, 9, 11, 12, 13, 15`) and interrupts (`MSIP/MTIP/MEIP/SSIP/STIP/SEIP`) drain older stages before delegating via `medeleg`/`mideleg` to `stvec` (S-mode) or `mtvec` (M-mode), supporting both Direct and Vectored trap modes. Reads of mip.SEIP combine the software bit and PLIC input. CSRRS and CSRRC update only the software bit so a simultaneous UART interrupt cannot be latched by an SBI timer update.

## 3. Privilege Architecture, RustSBI Boot & Sv32 MMU

![Exaon Core Privilege Stack & Sv32 MMU](assets/exaon_mmu_boot_flow.svg)

### Sv32 Virtual Memory (`exn_mmu`)

- **TLB Organization**: 16-entry fully-associative ITLB and 16-entry fully-associative DTLB with round-robin replacement and `SFENCE.VMA` invalidation.
- **0-Cycle Hit Path**: When `satp.MODE=1` and effective privilege is S or U (accounting for `mstatus.MPRV`/`MPP` on data accesses), TLB hits translate VA to PA combinationally in the same cycle.
- **L1D-Coherent Hardware PTW**: On TLB miss, the hardware page-table walker issues Level-1 and Level-0 PTE reads directly through `exn_dcache`, ensuring coherence with newly written dirty page-table entries without requiring software cache-clean flushes.
- **Page Sizes & Protection**: Supports both 4 KB base pages and 4 MB superpages (megapages with misaligned-superpage check), enforcing `V/R/W/X/U`, `A/D` dirty/accessed fault semantics, `mstatus.SUM`, and `mstatus.MXR`.

### Official RustSBI Boot Chain

Exaon Core includes a board-support firmware crate ([sw/rustsbi-exaon](../sw/rustsbi-exaon)) built on the upstream `rustsbi = "0.4"` crate (`riscv32imac-unknown-none-elf`):

1. Resets at `0x8000_0000` in M-mode, initializes NS16550A UART, and prints the official **RustSBI v0.4.1** banner.
2. Configures full-space PMP (`pmpaddr0`/`pmpcfg0`), exception/interrupt delegation (`medeleg`/`mideleg`), and `mcounteren` (exposing `cycle`/`time`/`instret` to S/U modes).
3. Transitions to S-mode via `MRET` at `0x8040_0000` with `a0 = 0` (`hartid`) and `a1 = 0x83e0_0000` (DTB pointer), servicing SBI v0.1 legacy and v2.0 Base/Time/IPI/RFENCE/DBCN/SRST calls.

## 4. SoC Memory Map & Cacheability

Default address decode in `exn_icache`, `exn_dcache`, and `exn_axi_router`:

| Address Range | Region / Device | Cache Policy | Notes |
| :--- | :--- | :--- | :--- |
| `0x0000_0000` – `0x000f_ffff` | On-chip SRAM | Cacheable | — |
| `0x0010_0000` – `0x0010_ffff` | SiFive Test Finisher (External) | **Uncached** | `0x5555` = poweroff, `0x3333` = fail |
| `0x0011_0000` – `0x01ff_ffff` | On-chip SRAM | Cacheable | — |
| `0x0200_0000` – `0x0200_ffff` | Internal CLINT (`ENABLE_CLINT=1`) | **Uncached** | `0x0000` `msip`, `0x4000` `mtimecmp`, `0xbff8` `mtime` |
| `0x0201_0000` – `0x0bff_ffff` | On-chip SRAM | Cacheable | — |
| `0x0c00_0000` – `0x0fff_ffff` | Internal SiFive PLIC (`ENABLE_PLIC=1`) | **Uncached** | Priority (`+0x4`), Enable (`+0x2000/+0x2080`), Claim (`+0x200004/+0x201004`) |
| `0x1000_0000` – `0x1000_00ff` | Internal NS16550A UART (`ENABLE_UART=1`) | **Uncached** | RBR/THR, IER, IIR/FCR, LCR, MCR, LSR, MSR, SCR; IRQ -> PLIC Src 1 |
| `0x1001_0000` – `0x1001_0fff` | DMA control and counters (CPU on `exn_soc`) | **Uncached** | 32-bit MMIO |
| `0x2000_0000` – `0x3fff_ffff` | Boot ROM / Flash | Cacheable | — |
| `0x4100_0000` – `0x4100_3fff` | CPU-local 2D engine, RGB332 framebuffer and controls | **Uncached** | Hardware in `exn_soc`, software fallback with `--display` in the standalone simulator |
| `0x5000_0000` – `0x5000_ffff` | Shared SRAM (`exn_soc`) | **Uncached** | 64 KiB, four byte lanes |
| `0x8000_0000` – `0x9fff_ffff` | Main Memory (4-beat INCR burst) | Cacheable (WB/WA) | 64 MB mapped in `Vexn_axi4_top` (`0x8000_0000`–`0x83ff_ffff`) |
| Other ranges | External MMIO / Peripherals | **Uncached** | Forwarded to external AXI4 bus |

## 5. Top-Level Parameters (`exn_axi4_top`)

| Parameter | Default | Linux SoC (`sim-linux`) | Description |
| :--- | :---: | :---: | :--- |
| `DUAL_ISSUE` | `1` | `1` | Set to 0 to disable second-slot issue while retaining wide fetch and eight stages |
| `RESET_PC` | `32'h8000_0000` | `32'h8000_0000` | Initial fetch PC after `rst_n` deassertion |
| `ICACHE_INDEX_BITS` | `4` (512 B) | `7` (4 KB) | 2-way L1I set index bits (`2^N` sets × 2 ways × 16 B) |
| `ICACHE_BURST_ENABLE` | `0` | `1` | Enable 4-word AXI4 INCR burst fills in `0x8000_0000` region |
| `DCACHE_INDEX_BITS` | `4` (512 B) | `7` (4 KB) | 2-way WB L1D set index bits (`2^N` sets × 2 ways × 16 B) |
| `L2_INDEX_BITS` | `0` | `0` | Unified read cache disabled by default. Set to 11 for 32 KiB. |
| `ENABLE_CLINT` | `1` | `1` | Instantiate internal CLINT (`msip`, `mtime`, `mtimecmp`) |
| `CLINT_BASE_HI` | `16'h0200` | `16'h0200` | Upper 16 bits of internal CLINT base address |
| `MTIME_DIV` | `1` | `10` | Clock divider for CLINT `mtime` increment rate |
| `ENABLE_PLIC` | `0` | `1` | Instantiate internal SiFive PLIC (`0x0c00_0000`) |
| `UART_TX_CYCLES` | `0` | `0` | Minimum serializer busy time in clocks. Zero preserves the byte-stream console. The FPGA wrapper sets this to ten bit periods. |
| `ENABLE_UART` | `0` | `1` | Instantiate internal NS16550A UART (`0x1000_0000`) |

## 6. Verification Suite & Benchmarks

### Functional & DiffTest Coverage

Core programs use the C++17 reference ISS (`tb/exn_difftest.hpp`) under four AXI backpressure seeds (0, 1, 7, 42). Standalone units and SoC boot tests use separate checks.

- **Issue and recovery** — `test_dual.S`, `test_scoreboard.S`, `test_fence.S` and the standalone predictor tests
- **Optional instructions** — `make test-zb` checks disabled traps, standalone decode and arithmetic, directed assembly and compiler-generated C workloads

- **Unit**: `exn_muldiv_tb.cpp` — 29,344 directed & randomized vectors for `exn_mul_pipe` and `exn_div`
- **ISA & Compliance**: `smoke_rv32im.S`, `exceptions.S`, `test_isa_rv32im.S`, `test_rv32ac.S` (full RV32C + LR/SC/AMO)
- **Privilege & MMU**: `test_priv_msu.S` (M/S/U transitions, `medeleg`/`mideleg`, `SRET`, `time` CSR), `test_sv32_mmu.S` (4KB/4MB walk, dirty L1D PTE coherence, Inst/Load/Store page faults, `SUM`)
- **Cache Stress & C Benchmarks**: `test_cache_torture.c`, `bench_branch.S`, `bench_mem.S`, `bench_muldiv.S`, `bench_c_kernel.c`, `bench_real_suite.c`
- **SoC & Firmware**: `test_soc_uart_plic.S` (NS16550A TX/RX + PLIC S-mode external IRQ claim/complete) and official **RustSBI v0.4.1** S-mode handoff smoke test on `Vexn_axi4_top`

### Current performance

See the [dual-issue comparison](../flows/compare/RESULTS.md) for matched workloads, physical timing and the width-one control. The table below records earlier experiments with smaller, directed programs.

### Historical single-issue measurements (`seed=0`, DiffTest Verified)

| Workload | Baseline (cyc / IPC) | +BPU & 1-cyc IF | +2-way L1I/L1D | +3-stage Mul | Speedup |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `bench_branch.S` | 14,804 / 0.375 | 7,579 / 0.732 | 6,637 / 0.836 | 6,637 / 0.836 | **2.23x** |
| `bench_mem.S` | 14,602 / 0.339 | 10,020 / 0.495 | 7,728 / 0.641 | 7,728 / 0.641 | **1.89x** |
| `bench_muldiv.S` | 15,818 / 0.127 | 14,122 / 0.142 | 14,122 / 0.142 | 5,887 / 0.340 | **2.69x** |
| `bench_c_kernel.c` (`-O2`) | 18,197 / 0.261 | 14,923 / 0.319 | 9,044 / 0.526 | 7,515 / 0.633 | **2.42x** |

## 7. CPU RTL Module Inventory (25 Verilog-2005 Modules)

| Module | Path | Role |
| :--- | :--- | :--- |
| `exn_axi4_top` | `rtl/top/exn_axi4_top.v` | Top-level AXI4 master wrapper (`clk`, `rst_n`, UART, trace, perf) |
| `exn_core` | `rtl/core/exn_core.v` | 8-stage RV32IMAC + M/S/U pipeline and control |
| `exn_ifetch` | `rtl/core/exn_ifetch.v` | 8-halfword instruction prefetch queue with BPU fast-redirect |
| `exn_rvc_dec` | `rtl/core/exn_rvc_dec.v` | RV32C 16-bit compressed instruction decompressor |
| `exn_bpu` | `rtl/core/exn_bpu.v` | Halfword-indexed branch predictor (32-entry indirect BTB, 256-entry BHT, 32 local predictors, 4-RAS) |
| `exn_decoder` | `rtl/core/exn_decoder.v` | RV32IMAC + Zicsr + privileged instruction decoder |
| `exn_imm_gen` | `rtl/core/exn_imm_gen.v` | Immediate sign-extension generator |
| `exn_regfile` | `rtl/core/exn_regfile.v` | 32×32 GPR register file with four read ports and two write ports (`x0` hardwired zero) |
| `exn_bitmanip` | `rtl/core/exn_bitmanip.v` | Optional RV32 Zba and Zbb decode and execution |
| `exn_alu` | `rtl/core/exn_alu.v` | 32-bit integer ALU |
| `exn_amo_alu` | `rtl/core/exn_amo_alu.v` | RV32A atomic read-modify-write ALU (`AMO*.W`) |
| `exn_branch` | `rtl/core/exn_branch.v` | Conditional branch comparator |
| `exn_mul_pipe` | `rtl/core/exn_mul_pipe.v` | Flushable 3-stage pipelined 32×32 multiplier |
| `exn_div` | `rtl/core/exn_div.v` | Flushable 16-iteration radix-4 divider |
| `exn_muldiv` | `rtl/core/exn_muldiv.v` | RV32M execution wrapper (`exn_mul_pipe` + `exn_div`) |
| `exn_csr` | `rtl/core/exn_csr.v` | M/S/U CSR file, delegation, PMP, and 64-bit counters |
| `exn_mmu` | `rtl/mmu/exn_mmu.v` | Sv32 MMU (16-entry ITLB/DTLB + L1D-coherent 2-level PTW) |
| `exn_sram_bank` | `rtl/cache/exn_sram_bank.v` | Synchronous single-port memory shared by the I-cache and optional L2 designs |
| `exn_icache` | `rtl/cache/exn_icache.v` | 2-way set-associative L1 I-cache (16B lines, snoopable) |
| `exn_data_bank` | `rtl/cache/exn_data_bank.v` | Synchronous, byte-enabled single-port memory for one L1D way |
| `exn_dcache` | `rtl/cache/exn_dcache.v` | 2-way write-back/write-allocate L1 D-cache (16B lines) |
| `exn_axi_arbiter` | `rtl/bus/exn_axi_arbiter.v` | Concurrent read/write AXI4 arbiter with hazard guard |
| `exn_axi_router` | `rtl/bus/exn_axi_router.v` | Internal CLINT/PLIC/UART vs external AXI4 router |
| `exn_clint` | `rtl/bus/exn_clint.v` | Core-local interruptor (`msip`, 64-bit `mtime`/`mtimecmp`) |
| `exn_plic` | `rtl/bus/exn_plic.v` | SiFive-compatible PLIC (M-mode Context 0, S-mode Context 1) |
| `exn_uart16550` | `rtl/bus/exn_uart16550.v` | NS16550A-compatible serial controller with 16B RX FIFO |

## Banked SRAM organization

L1I and the optional L2 instantiate `exn_sram_bank`. L1D uses `exn_data_bank` with byte writes. Each instance has one address, one enable and a write select. A write and a read cannot occur on the same port in one cycle. Deasserting enable holds the output. Reset clears cache validity outside SRAM.

| 4 KiB I-cache offset in words | Even bank row within set | Odd bank row within set | Return order |
|---|---:|---:|---|
| 0 | 0 | 0 | even, odd |
| 1 | 1 | 0 | odd, even |
| 2 | 1 | 1 | even, odd |
| 3 | disabled | 1 | odd only |

Each way uses two 256 × 32 data banks. Reads run in parallel with the existing tag lookup. Registered parity and way select order the output. A refill uses the beat parity to write one bank. A blocked response holds both bank outputs or the saved refill data. L1D has one synchronous 32-bit data bank per way, with 512 words at 4 KiB or 1024 at 8 KiB. A regular load hit starts the read in MEM and consumes it in MR. The page walker and atomic read-modify-write operations wait for the registered response. Dirty eviction primes word zero on address acceptance and advances only on accepted write beats.

For the 32 KiB L2, physical address bits 5:4 select one of four banks. Each bank contains 512 rows of 128 data bits plus 17 tag bits. Valid bits remain separate for reset and write invalidation. The existing lookup and replay states keep the selected bank stable. Small test instances with fewer than eight lines reduce the bank count to keep a nonempty row address.

Use `make check-banks` to check memory inference with Yosys before mapping. Use `make test-cache test-l2` to check returned words, stalls, fill errors, bank selection and replacement. These checks do not require a foundry memory compiler.

## Optional unified L2 read cache

Set `L2_INDEX_BITS` on `exn_axi4_top`. Zero bypasses L2. The tested values 10, 11 and 12 select 16, 32 and 64 KiB of data. Both L1 caches retain their original sizes. This is a single-core experiment with a direct-mapped read cache at the shared AXI arbiter.

```text
I-cache misses ─┐
                ├─ arbiter → registered L2 lookup → hit → replay four words
D-cache reads ──┘                                └ miss → AXI → fill on success
D-cache writes ─── invalidate indexed L2 entry ──────────→ AXI
```

Only aligned four-beat, 32-bit reads in 0x80000000–0x8fffffff can populate the cache. The lookup adds one cycle to the read path, including bypasses. A hit supplies one word per cycle. The original write channel remains independent. A write drops the indexed entry even for an alias and blocks installation of a conflicting refill. A failed read leaves its victim untouched. Reset clears valid bits. The data and tag arrays use synchronous reads. A real implementation needs SRAM mapping, bank layout, timing and power analysis.

There is no snoop interface for other bus masters. Keep the option disabled for memory updated by another bus master until the platform supplies cache maintenance or coherence. On this implementation FENCE.I drops the valid bits and cancels installation of an outstanding fill. It does not coordinate ownership with another writer.

Run `make test-l2` for sharing, conflicts, write hazards, errors, bypass and reset. Run `make test-core L2_INDEX_BITS=11` for randomized core checks. See the [capacity study](../flows/compare/L2.md) for the benchmark configuration.
