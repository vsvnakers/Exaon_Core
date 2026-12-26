# Yosys Synthesis Flow

Pure Verilog-2005 structural elaboration, assertion checks, and generic netlist synthesis.

## Targets

```sh
# Elaborate and check hierarchy / combinational loops
make -C flows/yosys check

# Full generic synthesis -> netlist, JSON, and cell statistics
make -C flows/yosys synth

# Override Yosys binary
make -C flows/yosys synth YOSYS=/path/to/yosys
```

Outputs are written under `build/yosys/`:
- `exn_axi4_top_synth.v`: Flattened generic gate netlist
- `exn_axi4_top.json`: JSON netlist for downstream visualization/analysis
- `stat.rpt`: Cell and flip-flop count summary
