# Paired RV32 RTL measurements

[Optional unified L2 and AXI latency sweep](L2.md)

See [front-end measurements](HYBRID.md) for current results, [P1](EIGHT.md) for the original eight-stage core and [six-stage measurements](RESULTS.md) for the updated front end, radix-4 divider, optional Zba/Zbb and [four additional cores](peers/README.md). The snapshots below cover earlier designs.

Run `make compare` from the repository root. This builds two Verilator simulators, builds each image once and runs all 20 images on both simulators. Set `JOBS=2` to limit the number of concurrent simulations. The normal `make test` flow stays independent.

* `make compare-setup` initializes the three comparison submodules and prepares the compiler. The RTL build applies the CVA6 bufferable patch to a temporary HPDcache copy under `build/compare`. The Apple Silicon default downloads and verifies the xPack GCC 15.2.0-1 archive. Allow several GB for tools and builds. Other hosts should supply an RV32IMC multilib GCC with newlib, for example `make compare RV_PREFIX=/opt/toolchain/bin/riscv-none-elf-`.
* `make compare-rtl` and `make compare-programs` build the simulators and programs separately. Use Python 3.9+, Bash, Git, a C++ compiler and Verilator (tested with 5.054). The parent Git commit pins the sources. [setup.sh](setup.sh) pins the tool archive digest.
* `python3 flows/compare/run.py` reuses the existing binaries. Inspect `build/compare/runs` for logs and `build/compare/results.csv` for the last successful run. [baseline.csv](baseline.csv) preserves the initial measurements outside the build directory. Compare image hashes before comparing revisions.

## Reproduce a checkout

Use Git with a normal clone. A source ZIP omits the submodules. The targets initialize only the required CVA6 dependencies (HPDcache, CVFPU and its divider). A recursive clone also downloads unrelated verification projects.

```sh
git clone --branch dev https://github.com/vsvnakers/Exaon_Core.git
cd Exaon_Core
git rev-parse HEAD                       # record this ID for repeat runs
git ls-tree HEAD third_party/             # exact upstream commits
make compare-deps                         # optional source prefetch
# Outside Apple Silicon, set RV_PREFIX as described above.
make compare
bash flows/compare/peers/run.sh           # optional, initializes four more cores
```

For repeat runs, check out the recorded parent commit before running these commands. Use the same compiler and compare the 20 image hashes with [pipeline.csv](pipeline.csv) first. To refresh a dependency intentionally, check out the desired upstream commit inside its submodule, stage its path in the parent and rerun the comparison before committing. Keep local changes outside the benchmark checkouts. `make clean` removes build products and leaves the submodules in place.

## Scheduling experiments

After `make compare`, use `bash flows/compare/schedule.sh` for two GCC and two Clang profiles. GCC supplies the shared newlib sysroot and linker. Set `RV_CLANG` to an RV32-capable clang executable and `RV_PREFIX` to the same GCC prefix used for the reference. Results go to `build/compare/schedule.csv` and leave the paired images unchanged. See [compiler results](RESULTS.md#compiler-scheduling).

## Cache sensitivity

After `make compare`, run `python3 flows/compare/cache.py` to rebuild 4/4, 8/4 and 4/8 KiB I/D variants. The script rechecks hashes, program status, CRC, retirement and timing buckets, then checks the 4/4 baseline against the paired run. Results go to `build/compare/cache.csv`. See the [archived sweep](cache.csv) and [interpretation](RESULTS.md#cache-sensitivity). Use `JOBS=2` to reduce simulation concurrency.

## Controls and limitations

| Setting | Both cores |
|---|---|
| Software | GCC 15.2.0, GNU C11, -O2, RV32IMC, ILP32, strict alignment, no linker relaxation. Startup and measurement code also use Zicsr. |
| Execution | One hart, M mode, translation off, no interrupts, zeroed 4 MiB RAM at 0x80000000, same stack and linker script |
| L1 | Separate 4 KiB I and D, two ways each, 16-byte lines, write-back D |
| Bus | 32-bit AXI data, one outstanding burst per direction, no random stalls. First read beat one cycle after address handshake, then one per cycle. |
| Timing | Differences of mcycle and minstret at the same program hooks. Timer reads include call overhead. The instret pair brackets the cycle pair by four extra retired instructions. |

[CVA6](https://github.com/openhwgroup/cva6/tree/bc70d82da186048a64b95060fb22f388895a2909) uses the single-issue fpga_linux_cv32a6 profile. [cv.sv](cv.sv) overrides capacity, ways, AXI data width and write policy. Its HPDcache, two commit ports and predictor remain distinct from Exaon. The common slave limits memory concurrency. These cycle ratios describe equal clocks in this model. Frequency, area, Linux performance and real DRAM behavior were not measured.

[CoreMark](https://github.com/eembc/coremark/tree/96a71e474305e2ba177bcc5427a46f5429582bc8) uses 2 KB performance seeds and three iterations. The port checks the seed and all three reference CRCs and compares the final CRC across cores. This short simulation does not meet the ten-second reporting rule. No official CoreMark score is claimed.

[Embench-IoT](https://github.com/embench/embench-iot/tree/09c2ed8c3b7008c95d08b038de4a3f6dc103ed70) uses all 19 workloads with upstream main, one warm-up and global scale 1. Each program must pass its own verifier. The runner rejects mismatched retired counts and invalid timing. The summary gives equal weight to workloads via the geometric mean of Exaon cycles divided by CVA6 cycles. CoreMark is excluded. This is a paired comparison without reference-board normalization.

## Interpreting the baseline

The Exaon-only columns from issued through id_empty are mutually exclusive and sum to measured cycles. The remaining event counters through mispred are also Exaon-only. They indicate where to investigate, without isolating the cause of the gap to CVA6. In particular, id_empty includes bubbles after redirects. Raw AXI transaction counts in the logs include startup and validation.

* CoreMark took 1,365,919 versus 1,176,047 cycles. Exaon spent 147,235 cycles on operand dependencies and 84,564 waiting for multiplication. Only 3,991 cycles fell into mem_wait.
* The Embench geometric mean was 1.224789. CVA6 used fewer cycles on 18 workloads. Exaon used 19.0% fewer on nsichneu, despite 630,799 instruction misses. Compare refill latency before extrapolating that advantage.
* On edn, multiply stalls accounted for 1,601,613 of 5,717,631 Exaon cycles. On matmult-int they accounted for 936,000 of 4,225,660. Test independent multiplies and dependent MAC chains separately. Measure bypass timing and issue throughput before changing the multiplier.
* In an isolated Exaon experiment, changing only u_bpu.INDEX_BITS from 5 to 7 in a temporary copy of rtl/core/exn_core.v expanded both the BTB and BHT. The same images passed with matching retired counts. The geometric mean cycle reduction across Embench was 1.41%. Statemate improved 6.19%, xgboost 5.24% and CoreMark 1.36%. The default RTL remains unchanged.

## Scoreboard and late bypass experiment

[scoreboard.csv](scoreboard.csv) compares the original [baseline](baseline.csv), a temporary multiplier-only build, the updated core, and the same CVA6 target. All 20 image hashes, retired counts, CRC fields and CVA6 cycle counts matched the baseline. The intermediate build kept the multiplier scoreboard and disabled late memory forwarding by selecting SRC_WAIT for memory operations with mem_phase different from MEM_DONE. These incremental gains depend on the order of the changes.

| Workload | Original cycles | Multiplier only | With memory bypass | CVA6 |
|---|---:|---:|---:|---:|
| CoreMark short run | 1,365,919 | 1,310,499 | 1,229,795 | 1,176,047 |
| edn | 5,717,631 | 4,359,909 | 4,355,859 | 3,756,931 |
| matmult-int | 4,225,660 | 3,601,660 | 3,601,660 | 3,329,725 |
| sglib-combined | 4,448,088 | 4,419,320 | 4,094,624 | 3,949,833 |

The geometric mean speedup across the 19 Embench programs was 1.0554× for multiply scheduling, then 1.0145× for late memory forwarding, or 1.0708× combined. The updated Exaon/CVA6 cycle ratio was 1.14384. The mul_wait bucket now counts dependent consumers waiting for the EX multiply. The original core held EX until the operation completed. Validate timing of the high-product adjustment and WB-to-EX mux before extrapolating equal-clock gains to silicon.

## Eight-stage dual issue

Run `make compare` and `bash flows/compare/width.sh` for the current eight-stage core. Run `python3 flows/compare/frontend.py` to rebuild P1, the preceding front end (eefe7aa) and the current core with both cache sizes. See [matched measurements](HYBRID.md) and [raw counters](hybrid.csv).

## Six-stage dual issue

On the six-stage revision, `bash flows/compare/width.sh` adds a six-stage control with DUAL_ISSUE=0 and writes `build/compare/dual_issue.csv`. The [archived five-stage results](single_issue.csv) include the scoreboard and late bypass. The [four-way comparison](dual_issue.csv) requires matching image hashes, retired counts, CRC fields and CVA6 cycles. All 20 programs passed. The scalar column comes from the previous run.

| Workload | Five stages ×1 | Six stages ×1 | Six stages ×2 | CVA6 ×1 |
|---|---:|---:|---:|---:|
| CoreMark short run, cycles | 1,229,795 | 1,076,483 | 950,211 | 1,176,047 |
| Embench, speed relative to five stages | 1.000× | 1.195× | 1.396× | 1.144× |

The six-stage width-one control retains the larger fetch queue, wider cache reads, two decode entries and separate commit. Relative to this control, enabling slot two improves throughput by 13.29% on CoreMark and 16.85% on Embench. Relative to CVA6 the gains are 23.77% and 22.07%. These are equal-frequency ratios. In particular, the Embench gain over width one disappears if dual issue reduces clock frequency by more than 14.4%. Check the dual predictor lookup, 4R2W register file and four forwarding paths during synthesis.

The `issued` bucket counts cycles with at least one issue. The separate `dual` event counts second-slot issues. Their sum equals retired minus four in this measurement window. CoreMark had 203,393 pairs in 683,740 issue cycles. Empty ID cycles fell from 234,913 to 136,698 while RAW stalls rose from 56,026 to 77,026. The aggregate change includes interactions between fetch and issue.

The dual core beat the five-stage scalar on all 20 programs and CVA6 on 19. On ud, division occupied 1,237,005 of 3,918,153 cycles and the branch predictor missed 133,879 of 435,546 controls. Measure a faster divider and predictor separately. On nsichneu only 13 pairs issued, with 771,247 I-cache misses. Its speedup came almost entirely from the changes retained in the width-one control.
