# cocotb Verification Flow

Python-driven verification scaffold supporting open-source simulators (`verilator`, `icarus`).

## Usage

```sh
pip install cocotb

# Run smoke test with Verilator (default)
make -C flows/cocotb

# Run with Icarus Verilog
make -C flows/cocotb SIM=icarus
```
