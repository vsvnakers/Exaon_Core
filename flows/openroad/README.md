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
