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
