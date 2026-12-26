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
|  |      |            ^            |            |            |            |  |
|  |      |            |     EX/MEM/WB Bypass    |            |            |  |
|  |      |            +------------+------------+------------+            |  |
|  |      |                                      |                         |  |
|  |      v                                      |                         |  |
|  |  +------------+                             |                         |  |
|  |  | exn_icache | <--- store invalidate       |                         |  |
|  |  +-----+------+      & FENCE.I flush        |                         |  |
|  |        |                                    |                         |  |
|  |        +-----------------+------------------+                         |  |
|  |                          v                                            |  |
|  |                  +-----------------+                                  |  |
|  |                  | exn_axi_arbiter |  (LSU priority over IFU)         |  |
|  |                  +--------+--------+                                  |  |
|  |                           v                                           |  |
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
| **IF** | Issues instruction fetches to `exn_icache`; holds pending fetch state and drops stale responses on branch redirect, trap, or serializing instructions. |
| **ID** | Reads register file (`exn_regfile`), resolves EX/MEM/WB operand forwarding, and interlocks on load-use or multi-cycle `exn_muldiv` hazards. |
| **EX** | Decodes control signals (`exn_decoder`), executes ALU (`exn_alu`), branch resolution (`exn_branch`), iterative M-extension (`exn_muldiv`), CSR access (`exn_csr`), and precise exception detection. |
| **MEM** | Performs load/store alignment, byte-strobe generation, and AXI4 data transfers through `exn_axi_arbiter`; snoops store addresses into `exn_icache`. |
| **WB** | Commits architectural register writes to `exn_regfile` and pulses `retire_valid` / `retire_pc`. |

### Hazard & Trap Handling

- **Forwarding**: Full bypass from EX (non-load, ready), MEM (after response), and WB into ID.
- **Load-Use / M-Ext**: Single-cycle bubble on load-use dependency; EX stalls in place while `exn_muldiv` completes (16 cycles for `MUL*`, 32 cycles for `DIV*`/`REM*`).
- **Control Flow**: Branch and jump redirects resolve in EX and flush IF/ID.
- **Serialization & Precise Traps**: `SYSTEM` and `FENCE*` instructions serialize through the pipeline. Exceptions (`mcause` 0, 2, 4, 6, 11) drain older stages before updating `mepc`/`mcause`/`mtval`/`mstatus` and redirecting to `mtvec`.

## Memory Map & Caching

Default address regions in `exn_icache` and `exn_axi_router`:

| Address Range | Region | I-Cache Policy |
| :--- | :--- | :--- |
| `0x0000_0000` - `0x01ff_ffff` | On-chip SRAM | Cacheable |
| `0x0200_0000` - `0x0200_ffff` | Internal CLINT (`ENABLE_CLINT=1`) | Uncached |
| `0x0201_0000` - `0x0fff_ffff` | On-chip SRAM | Cacheable |
| `0x2000_0000` - `0x3fff_ffff` | Boot ROM / Flash | Cacheable |
| `0x8000_0000` - `0x9fff_ffff` | Main Memory (burst-capable) | Cacheable |
| Other ranges | MMIO / Peripherals | Uncached |

CLINT register offsets relative to `{CLINT_BASE_HI, 16'h0000}`:

- `0x4000` / `0x4004`: `mtimecmp` low / high (RW)
- `0xbff8` / `0xbffc`: `mtime` low / high (RO)

## Top-Level Parameters (`exn_axi4_top`)

| Parameter | Default | Description |
| :--- | :--- | :--- |
| `RESET_PC` | `32'h8000_0000` | Initial fetch address after `rst_n` deassertion |
| `ICACHE_INDEX_BITS` | `4` | Direct-mapped I-cache depth (`2^N` words) |
| `ICACHE_BURST_ENABLE` | `0` | Enable 4-word AXI4 INCR burst fills in `0x8000_0000` region |
| `ENABLE_CLINT` | `1` | Instantiate internal CLINT timer and router decode |
| `CLINT_BASE_HI` | `16'h0200` | Upper 16 bits of internal CLINT base address |

## Module Inventory

| Module | Path | Role |
| :--- | :--- | :--- |
| `exn_axi4_top` | `rtl/top/exn_axi4_top.v` | Top-level AXI4 master wrapper (`clk`, `rst_n`) |
| `exn_core` | `rtl/core/exn_core.v` | 5-stage RV32IM pipeline and control |
| `exn_decoder` | `rtl/core/exn_decoder.v` | Instruction decoder |
| `exn_imm_gen` | `rtl/core/exn_imm_gen.v` | Immediate generator |
| `exn_regfile` | `rtl/core/exn_regfile.v` | 32x32 register file (`x0` hardwired zero) |
| `exn_alu` | `rtl/core/exn_alu.v` | Integer ALU |
| `exn_branch` | `rtl/core/exn_branch.v` | Conditional branch comparator |
| `exn_muldiv` | `rtl/core/exn_muldiv.v` | Shared iterative multiplier/divider |
| `exn_csr` | `rtl/core/exn_csr.v` | M-mode CSR file and interrupt/exception state |
| `exn_icache` | `rtl/cache/exn_icache.v` | Direct-mapped instruction cache |
| `exn_axi_arbiter` | `rtl/bus/exn_axi_arbiter.v` | IFU/LSU single-outstanding AXI4 arbiter |
| `exn_axi_router` | `rtl/bus/exn_axi_router.v` | Local CLINT / external AXI4 address router |
| `exn_clint` | `rtl/bus/exn_clint.v` | 64-bit `mtime` / `mtimecmp` timer |
