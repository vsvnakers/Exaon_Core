# Verilator Flow

Cycle-accurate RTL lint, C++/SystemVerilog simulation, and optional VCD waveform generation.

## Targets

```sh
# Full lint + muldiv unit test + core regression
make -C flows/verilator

# Lint only (-Wall)
make -C flows/verilator lint

# Run core regression with VCD waveform capture (smoke_rv32im_seed0.vcd, exceptions_seed0.vcd)
make -C flows/verilator wave

# Custom seed or toolchain override
make -C flows/verilator sim-core SEEDS="0 13" VERILATOR=/path/to/verilator
```

Outputs are written under `build/verilator/`.
