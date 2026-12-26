# Exaon Architecture

## Top-Level Block Diagram

```
+-----------------------------------------------------------------------------+
|                               exn_axi4_top                                  |
|  +-----------------------------------------------------------------------+  |
|  |                               exn_core                                |  |
|  |                                                                       |  |
|  |   +------+     +------+     +------+     +------+     +------+        |  |
|  |   |  IF  | --> |  ID  | --> |  EX  | --> | MEM  | --> |  WB  |        |  |
|  |   +--+---+     +------+     +--+---+     +--+---+     +------+        |  |
|  |      |  ^         ^            |   |        |            |            |  |
|  |      |  |         |     EX/MEM/WB Bypass    |            |            |  |
|  |      |  |         +------------+------------+------------+            |  |
|  |      |  |                      |            |                         |  |
|  |      |  +---- exn_bpu <--------+            |                         |  |
|  |      |      (BTB/BHT/RAS)   (train/fix)     |                         |  |
|  |      v                                      v                         |  |
|  |  +------------+                       +------------+                  |  |
|  |  | exn_icache | <-- snoop / FENCE.I   | exn_dcache | <-- FENCE flush  |  |
|  |  | (2-way L1I)|                       | (2-way WB) |                  |  |
|  |  +-----+------+                       +--+------+--+                  |  |
|  |        |                                 |      |                     |  |
|  |        +----------------+----------------+      | (4-beat writeback   |  |
|  |                         v                       v  & uncached writes) |  |
|  |                  +-------------------------------+                    |  |
|  |                  |       exn_axi_arbiter         |                    |  |
|  |                  | (concurrent RD / WR channels) |                    |  |
|  |                  +---------------+---------------+                    |  |
|  |                                  v                                    |  |
|  |                  +-----------------+     +-----------+                |  |
|  |                  | exn_axi_router  | --> | exn_clint | (optional)     |  |
|  |                  +--------+--------+     +-----------+                |  |
|  +---------------------------|-------------------------------------------+  |
+------------------------------|----------------------------------------------+
                               v
                         AXI4 Master Bus
                        (m_axi_aw/w/b/ar/r)
```

## Pipeline Overview

| Stage | Responsibilities |
| :--- | :--- |
| **IF** | Queries `exn_bpu` and issues pipelined 1-cycle hit fetches to `exn_icache`; drops stale in-flight fetches on mispredict, trap, or serializing instructions. |
| **ID** | Reads register file (`exn_regfile`), resolves EX/MEM/WB operand forwarding, and interlocks on load-use or multi-cycle M-extension hazards. |
| **EX** | Decodes control signals (`exn_decoder`), executes ALU (`exn_alu`), branch verification (`exn_branch`), 3-stage multiplier / 32-cycle divider (`exn_muldiv`), CSR access (`exn_csr`), and precise exception detection. Trains `exn_bpu` and redirects on mispredict. |
| **MEM** | Performs load/store alignment, byte-strobe generation, and 1-cycle hit accesses to `exn_dcache`; snoops store addresses into `exn_icache`. |
| **WB** | Commits architectural register writes to `exn_regfile` and outputs retire trace (`retire_valid`, `retire_pc`, `retire_inst`, `retire_wen`, `retire_rd`, `retire_wdata`, `retire_trap`). |

### Hazard, Coherence & Trap Handling

- **Forwarding**: Full bypass from EX (non-load, ready), MEM (non-load), and WB into ID.
- **Branch Prediction (`exn_bpu`)**: 32-entry tagged BTB, 32-entry 2-bit saturating BHT, and 4-entry non-speculative RAS. Any target/direction mismatch in EX flushes IF/ID and redirects cleanly.
- **Load-Use / M-Ext**: Single-cycle bubble on load-use dependency; EX stalls while `exn_mul_pipe` (3 cycles) or `exn_div` (32 cycles) completes, waking on `done` without an extra bubble cycle.
- **Cache Coherence (`FENCE` / `FENCE.I`)**: Both `FENCE` and `FENCE.I` clean all dirty lines in `exn_dcache` to backing memory; `FENCE.I` additionally invalidates `exn_icache` and flushes `exn_bpu`.
- **Precise Traps**: `SYSTEM` and `FENCE*` instructions serialize through the pipeline. Exceptions (`mcause` 0, 2, 4, 6, 11) and timer interrupts (`mcause` `0x8000_0007`) drain older stages before updating `mepc`/`mcause`/`mtval`/`mstatus` and redirecting to `mtvec`.

## Memory Map & Caching

Default address regions in `exn_icache`, `exn_dcache`, and `exn_axi_router`:

| Address Range | Region | Cache Policy |
| :--- | :--- | :--- |
| `0x0000_0000` - `0x01ff_ffff` | On-chip SRAM | Cacheable |
| `0x0200_0000` - `0x0200_ffff` | Internal CLINT (`ENABLE_CLINT=1`) | Uncached |
| `0x0201_0000` - `0x0fff_ffff` | On-chip SRAM | Cacheable |
| `0x2000_0000` - `0x3fff_ffff` | Boot ROM / Flash | Cacheable |
| `0x8000_0000` - `0x9fff_ffff` | Main Memory (4-beat INCR burst) | Cacheable (WB/WA) |
| Other ranges | MMIO / Peripherals | Uncached |

CLINT register offsets relative to `{CLINT_BASE_HI, 16'h0000}`:

- `0x4000` / `0x4004`: `mtimecmp` low / high (RW)
- `0xbff8` / `0xbffc`: `mtime` low / high (RO)

## Top-Level Parameters (`exn_axi4_top`)

| Parameter | Default | Description |
| :--- | :--- | :--- |
| `RESET_PC` | `32'h8000_0000` | Initial fetch address after `rst_n` deassertion |
| `ICACHE_INDEX_BITS` | `4` | 2-way L1I set index bits (`2^N` sets x 2 ways x 16B = 512B default) |
| `ICACHE_BURST_ENABLE` | `0` | Enable 4-word AXI4 INCR burst fills in `0x8000_0000` region |
| `DCACHE_INDEX_BITS` | `4` | 2-way WB L1D set index bits (`2^N` sets x 2 ways x 16B = 512B default) |
| `ENABLE_CLINT` | `1` | Instantiate internal CLINT timer and router decode |
| `CLINT_BASE_HI` | `16'h0200` | Upper 16 bits of internal CLINT base address |

## Benchmark Progression (`seed=0`, DiffTest Verified)

Measured on the built-in Verilator AXI4 burst RAM harness (`ICACHE_BURST_ENABLE=1`):

| Workload | Baseline (cyc / IPC) | +BPU & 1-cyc IF | +2-way L1I/L1D | +3-stage Mul (Final) | Speedup |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `bench_branch.S` | 14,804 / 0.375 | 7,579 / 0.732 | 6,637 / 0.836 | 6,637 / 0.836 | **2.23x** |
| `bench_mem.S` | 14,602 / 0.339 | 10,020 / 0.495 | 7,728 / 0.641 | 7,728 / 0.641 | **1.89x** |
| `bench_muldiv.S` | 15,818 / 0.127 | 14,122 / 0.142 | 14,122 / 0.142 | 5,887 / 0.340 | **2.69x** |
| `bench_c_kernel.c` (`-O2`) | 18,197 / 0.261 | 14,923 / 0.319 | 9,044 / 0.526 | 7,515 / 0.633 | **2.42x** |

## Module Inventory

| Module | Path | Role |
| :--- | :--- | :--- |
| `exn_axi4_top` | `rtl/top/exn_axi4_top.v` | Top-level AXI4 master wrapper (`clk`, `rst_n`) |
| `exn_core` | `rtl/core/exn_core.v` | 5-stage RV32IM pipeline and control |
| `exn_bpu` | `rtl/core/exn_bpu.v` | Branch prediction unit (32-entry BTB/BHT + 4-entry RAS) |
| `exn_decoder` | `rtl/core/exn_decoder.v` | Instruction decoder |
| `exn_imm_gen` | `rtl/core/exn_imm_gen.v` | Immediate generator |
| `exn_regfile` | `rtl/core/exn_regfile.v` | 32x32 register file (`x0` hardwired zero) |
| `exn_alu` | `rtl/core/exn_alu.v` | Integer ALU |
| `exn_branch` | `rtl/core/exn_branch.v` | Conditional branch comparator |
| `exn_mul_pipe` | `rtl/core/exn_mul_pipe.v` | 3-stage pipelined 32x32 multiplier |
| `exn_div` | `rtl/core/exn_div.v` | 32-cycle restoring divider |
| `exn_muldiv` | `rtl/core/exn_muldiv.v` | RV32M execution wrapper (`exn_mul_pipe` + `exn_div`) |
| `exn_csr` | `rtl/core/exn_csr.v` | M-mode CSR file and interrupt/exception state |
| `exn_icache` | `rtl/cache/exn_icache.v` | 2-way set-associative instruction cache (16B lines) |
| `exn_dcache` | `rtl/cache/exn_dcache.v` | 2-way write-back/write-allocate data cache (16B lines) |
| `exn_axi_arbiter` | `rtl/bus/exn_axi_arbiter.v` | Concurrent read/write AXI4 arbiter with hazard guard |
| `exn_axi_router` | `rtl/bus/exn_axi_router.v` | Local CLINT / external AXI4 address router |
| `exn_clint` | `rtl/bus/exn_clint.v` | 64-bit `mtime` / `mtimecmp` timer |
