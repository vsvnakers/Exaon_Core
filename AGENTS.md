# Exaon Core

- Develop and commit on `dev`. Keep `core/e1`, `core/e2`, `core/p1` and `core/rv32` at their tagged snapshots. Use detached worktrees for comparisons. See `docs/versions.md`.
- Start with `docs/architecture.md`. The current RV32IMAC core uses eight stages (IF, PD, ID, EX, MEM, MR, WB, COMMIT) and in-order dual issue. Slot 2 handles integer ALU operations and conditional branches.
- RV64 bring-up uses `rtl/rv64/filelist.f` and `make docker-rv64`. Keep shared modules at XLEN=32 by default and preserve the RV32 top-level interfaces. See `flows/rv64/README.md`.
- Keep the experimental RV32 vector unit opt-in (EXN_VECTOR). Keep CUSTOM-0 dot products optional (EXN_DP4A). Preserve the one-entry vector scoreboard, store/reduction chaining and precise restart on packed memory faults. Run `make test-int8 test-zve bench-vector TOOLCHAIN=llvm` with QEMU or `make docker-int8` and see `flows/int8/README.md`. For ISA changes rerun the pinned RV32 Zve32x suite in `flows/zve/README.md`. Keep misa.V clear and the default scalar device tree unchanged.
- For memory-system work use `rtl/soc/exn_soc.sv`, `make test-soc` and `make bench-soc`. See `flows/soc/README.md` for software ownership rules. Keep the Verilog-only CPU flow independent.
- The SoC defaults to 8 KiB per L1. Run `make test-video test-warp test-seip` for graphics, compute loads and interrupt isolation. Run `make linux-image` then `make bench-video` for the Linux game. See `flows/video/README.md`.
- Check SRAM inference with `make check-banks` and verify physical timing with the target memories. Use `flows/openroad/measure.sh` then `close.sh` on both designs. Keep Zba/Zbb optional.
- Run `make test test-cache test-l2 test-zb` after RTL changes. For performance work, run `make compare` and check image hashes against `flows/compare/pipeline.csv`. Use `flows/compare/eight.csv` for P1, `flows/compare/frontend.csv` for eefe7aa and `flows/compare/hybrid.csv` for current cycles. Run `python3 flows/compare/frontend.py` for both L1 sizes and refill overlap events. Keep cycle gains separate from clock frequency changes.
- The optional `exn_fpga_top` connects board IP over AXI. Use `make test-fpga` and see `flows/fpga/README.md`. Preserve the CPU and SoC top-level ports.
- At handoff, update the focus above if it changed and summarize the result and next step in the commit message.
