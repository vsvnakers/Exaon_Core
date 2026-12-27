# Verilator Flow

Cycle-accurate RTL lint, C++/SystemVerilog DiffTest simulation, 64MB SoC/Linux simulation, and VCD waveform capture.

## Targets

```sh
# Full lint + muldiv unit test + 12-program DiffTest core regression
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
