# Synopsys ZeBu Emulation Flow

Hardware emulation wrapper and UTF starter scaffold for compiling `exn_axi4_top` onto Synopsys ZeBu.

## Files

- `exn_zebu_top.sv`: Emulation wrapper (`exn_zebu_top`) exposing `emu_axi_*` for AXI4 transactor/ZEMI-3 binding, observability triggers, and `zceiClockPort` under `` `ifdef ZEBU ``
- `project.utf`: ZeBu UTF project template (top module, filelist, clock config, transactor notes)
- `filelist.f`: Combined RTL and emulation top filelist
- `Makefile`: Local Verilator pre-emulation lint + `zCui` compile entrypoint

## Usage

```sh
# Local pre-emulation lint check (runs without ZeBu license)
make -C flows/zebu lint

# Compile emulation image on a ZeBu host
make -C flows/zebu compile
```
