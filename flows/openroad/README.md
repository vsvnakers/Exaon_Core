# OpenROAD Flow (RTL-to-GDSII)

Integration scaffold for [OpenROAD-flow-scripts (ORFS)](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts) targeting `exn_axi4_top`.

## Files

- `config.mk`: ORFS design definition (`DESIGN_NAME=exn_axi4_top`, RTL filelist, floorplan/placement defaults)
- `constraint.sdc`: Clock definition (`clk`, default `5.0 ns`), I/O delays, and `rst_n` false path
- `Makefile`: Local preflight check plus stage-by-stage ORFS wrappers

## Usage

```sh
# Local RTL & Yosys preflight check (does not require ORFS)
make -C flows/openroad preflight

# Full RTL-to-GDSII flow via OpenROAD-flow-scripts
make -C flows/openroad flow ORFS_DIR=/path/to/OpenROAD-flow-scripts PLATFORM=nangate45

# Run individual stages (synth, floorplan, place, cts, route, finish)
make -C flows/openroad synth ORFS_DIR=/path/to/OpenROAD-flow-scripts PLATFORM=sky130hd
```

## Reproducible benchmark configuration through CTS

For the [RV64 measurement and RV32 comparison](../rv64/README.md), use `measure.sh rv64` and `CLOCK_NS=10.0` for both designs. The RV64 target maps eight SRAM macros and times its synchronous reset. The default clock period for the other targets remains 5 ns.

From the repository root, run one command at a time. The Docker image is pinned by digest in [measure.sh](measure.sh). Docker must support Linux amd64 containers. The script sets OpenMP environment variables for emulation on Apple Silicon.

```sh
bash flows/openroad/measure.sh
bash flows/openroad/measure.sh zb
RTL_DIR=/absolute/path/to/previous/rtl PPA_DIR="$PWD/build/previous" bash flows/openroad/measure.sh
```

Each run copies the input RTL to a new directory under `build/openroad` or the specified unused `PPA_DIR`. Yosys flattens `exn_axi4_top` with two 4 KiB caches and instruction bursts, then maps to Nangate45 typical. OpenROAD uses 45% initial utilization, placement density 0.65, placement-based wire RC, design repair, legalization and propagated clocks. The separate full ORFS targets above may use different cache parameters.

Inspect `area.rpt` for mapped cell area, `physical.log` for placed and CTS statistics, and `cts.rpt` and `cts.min.rpt` for setup and hold paths. The 5 ns constraint includes 1 ns I/O delays. A negative setup slack misses 200 MHz. Clock estimates exclude routing and extracted parasitics. Cache arrays use standard cells in this flow. No SRAM macros are inferred.

## Post-CTS timing repair

Use the same input constraints for both versions. After a successful measurement run, pass its output directory to `bash flows/openroad/close.sh build/openroad/<run>`. The script reuses the image digest, database and SDC from that directory. It prints restored setup and hold slack before repairing setup (50 ps margin), legalizing, repairing hold (20 ps margin), legalizing again and recomputing placement RC. Compare restored slack with `physical.log` before using the result.

Raw `cts.*` files remain available. Inspect `close.log`, `closed.rpt` and `closed.min.rpt` for the repaired state. A successful tool exit only means the flow finished. Check both slack signs and total negative slack before claiming closure. Measurements are still pre-route.

## Matched cache and video measurements

```sh
L1_BITS=7 PPA_DIR="$PWD/build/ram4" bash flows/openroad/measure.sh l1-sram
bash flows/openroad/close.sh build/ram4
L1_BITS=8 PPA_DIR="$PWD/build/ram8" bash flows/openroad/measure.sh l1-sram
bash flows/openroad/close.sh build/ram8
PPA_DIR="$PWD/build/video-ppa" bash flows/openroad/measure.sh video
bash flows/openroad/close.sh build/video-ppa
```

The CPU pair uses the same ABC strash and map script and 5 ns constraint. The `l1-sram` mode maps the two synchronous D-cache ways to four or eight byte-masked FakeRAMs and replaces the single-port I-cache data banks in a disposable RTL copy with four or eight Nangate45 256×32 FakeRAM macros. The extra depth uses a registered read selector. The optional CPU L2 is off. Tags use standard cells. Use `ic-sram` on the six-stage baseline (3a7ff42) to map only L1I, leaving its asynchronous L1D in standard cells. See [matched CPU measurements](../compare/EIGHT.md). Do not compare these areas directly with the historical all-cell results. `video` measures exn_video alone with six 1024×32 FakeRAMs, excluding the CPU MMIO adapter. Check the closed OpenROAD design area with macros included. Yosys standard-cell area alone omits the SRAMs.

FakeRAM provides timing and geometry models for these experiments. A production memory compiler, routing, extracted parasitics and multi-corner timing checks are still required.

### Compare timing targets from the same CTS checkpoint

Use a fresh directory per repair run. The following example repeats setup and hold repair at 4.5 ns, using the original `cts.odb` and the same library and tool image. The input and output delays remain 20% of the selected clock period. Run this for each core revision and L1 size after the normal 5 ns measurement.

```sh
bash flows/openroad/retime.sh build/ram4 build/ram4-45 4.5
bash flows/openroad/retime.sh build/ram8 build/ram8-45 4.5
```

Check final setup, hold and TNS before using the clock estimate. This is a placement-based experiment. Each repair run may resize different cells. See [the P1 comparison](../compare/HYBRID.md).

## RV64

See the [LP64 measurements and commands](../rv64/perf/README.md) for `measure.sh rv64` and `measure.sh cv64`. The former uses separate 8 KiB L1s by default and also accepts `RV64_L1_BITS=9` or `11` for 4 or 16 KiB per side. The latter uses the pinned CVA6 sources from `make compare-deps`. Use `check_rv64.sh` with both report directories after `make compare-rv64` to check the SRAM substitutions against RTL.
