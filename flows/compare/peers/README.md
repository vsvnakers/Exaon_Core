# RV32IMC local-memory comparisons

After `make compare`, run `bash flows/compare/peers/run.sh` from the repository root. The script initializes four pinned submodules under `third_party/` (also available via `make peers-deps`), builds them with Verilator, and writes `build/peers/peers.csv` and individual logs. To reuse the peer builds after another Exaon run, use `(cd build/peers && python3 ../../flows/compare/peers/compare.py)`.

Each peer runs the exact same 4 MiB memory image as Exaon and CVA6. A short reset stub outside the timed region jumps to the common entry point. On Ibex and CORE-V it first clears mcountinhibit. SCR1 resets with its counters enabled. A result needs a matching SHA-256, successful program verification, matching retired count and CRC field. CoreMark is a three-iteration check. Embench uses the geometric mean of the 19 individual cycle ratios.

| Core | Configuration |
|---|---|
| lowRISC Ibex | RV32I, single-cycle multiplier option, writeback stage, branch target ALU and branch predictor enabled |
| OpenHW CV32E40P | Default RV32IMC without PULP or FPU |
| OpenHW CV32E40X | Default integer core with extension interface disabled |
| Syntacore SCR1 | RV32IMC MAX |

These four cores have independent, always-ready instruction and data ports with one-cycle responses and no cache miss penalty. Exaon and CVA6 continue to use their separate 4 KiB I/D caches and shared AXI RAM model. The local-memory comparison measures cycles for these specific systems. It cannot isolate core IPC from memory effects or establish a frequency, area or power ranking.
