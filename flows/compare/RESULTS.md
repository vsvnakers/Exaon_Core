# Historical RV32 dual-issue measurements

See [current front end versus P1](FRONTEND.md) and [eight stages versus six](EIGHT.md).

[Per-program cycles and hashes](pipeline.csv) · [Area and timing](../openroad/measurements.csv) · [Benchmark controls](README.md) · [Physical flow](../openroad/README.md)

## Banked SRAM results

The banked RTL reproduced all 160 rows of the [L2 latency sweep](l2.csv) exactly. For the isolated 4 KiB I-cache with burst fills, Yosys 0.68 and ABC mapped the design to Nangate45 standard cells. Area fell 15.30% from 398,915 to 337,884 µm². This estimate uses flip-flops for storage. See the [bank layout and verification commands](../../docs/architecture.md#banked-sram-organization).

The clock estimates below predate both the optional L2 and banking. Only use them with their original RTL snapshots.

## Fetch, cache and predictor update

The [20-image run](pipeline.csv) compares the front-end update with the [preceding six-stage design](optimized.csv). Both use 4 KiB I/D caches and GCC 15.2.0 with the same image hashes, retired instruction counts and verification results. CoreMark runs three iterations. Embench is a geometric mean of 19 per-program speedups. The updated design saves cycles on every image, ranging from three cycles on depthconv to 10.04% higher throughput on slre.

| Equal-clock reference | CoreMark | Embench | Wins |
|---|---:|---:|---:|
| Preceding six-stage dual | 1.0151× | 1.0294× | 20/20 |
| Updated core with one slot | 1.1946× | 1.1959× | 20/20 |
| CVA6 | 1.3452× | 1.3313× | 20/20 |
| Ibex | 1.1554× | 1.1240× | 18/20 |
| CV32E40P | 1.3500× | 1.2530× | 18/20 |
| CV32E40X | 1.3448× | 1.2443× | 18/20 |
| SCR1 | 1.5968× | 1.5864× | 19/20 |

Only CVA6 uses comparable caches and AXI memory. The [other four peers](peers/README.md) use independent one-cycle memories. Ibex still wins nsichneu and xgboost. No physical clocks are inferred for other cores.

The following cumulative experiments use the same images. CoreMark mispredictions fell from 16,397 to 14,345. Its RAW waits rose from 76,885 to 80,860 even as total cycles fell. Across the suite, memory waits fell from 3,262,050 to 2,857,277. On nsichneu, early restart alone cuts cycles from 5,395,071 to 5,221,354.

| Cumulative RTL changes | CoreMark cycles | Embench vs previous dual |
|---|---:|---:|
| Previous dual | 887406 | 1.0000× |
| Parallel I-cache ways, offset-1 pairs and D-cache last-beat response | 882521 | 1.0170× |
| Allocate conditional predictions on static misses and skip direct JAL allocation | 874371 | 1.0274× |
| Forward the first available fetch pair during line fill | 874236 | 1.0294× |

### 200 MHz timing check

[Matched physical results](../openroad/closure.csv) for the default ISA use identical 4 KiB I/D caches, Nangate45 typical, a 5 ns target and placement RC. Each design starts from its own CTS database. The restored slack matches the original report in both cases.

| Design | Raw CTS MHz | Repaired MHz | Setup / hold slack in ns | TNS in ns | Repaired cell area in µm² |
|---|---:|---:|---:|---:|---:|
| Preceding dual | 197.90 | 203.03 | +0.0745 / +0.0873 | 0.00 | 848932 |
| Updated dual | 174.26 | 202.48 | +0.0613 / +0.0842 | 0.00 | 885203 |

Both designs meet 200 MHz after setup and hold repair. The updated design needs more physical optimization. Its raw setup slack is −0.7385 ns. The repaired critical path runs from `u_ifetch.q_half[0][1]` to `u_icache.alt_next[3]`. The subsequent banking change separates odd and even words to reduce read multiplexing.

At the individual estimated clocks, throughput improves by 1.23% on CoreMark and 2.66% on Embench. 18/20 workloads improve. depthconv and edn lose slightly. Cell area increases 4.27%, so throughput per area decreases. These are placement estimates before routing. The optional extension has no updated clock estimate.

### Compiler scheduling

[Compiler runs](schedule.csv) keep RV32IMC, ILP32, -O2, startup, counter hooks, newlib and GNU linking fixed. The program binaries differ, so the compiler experiment is separate from peer comparisons. The port stays compiled by GCC because Clang inserts an additional instruction between the initial counter reads. Every run checks program status, CRC, cycle accounting and the four-instruction counter offset.

| Compiler profile | CoreMark cycles | Embench vs GCC default |
|---|---:|---:|
| GCC 15.2.0 | 874236 | 1.0000× |
| GCC with `-mtune=sifive-7-series` | 893015 | 0.9709× |
| Clang 23.1.7 | 834597 | 1.0471× |
| Clang with `-mtune=sifive-7-series` | 788504 | 1.0460× |

Tuned Clang retires 705,923 instructions on CoreMark versus 800,034 with default Clang, while RAW waits increase from 107,278 to 107,927. Its gain comes largely from executing fewer instructions. Only nine images improve over default GCC with either Clang profile. Keep tuning opt-in and check each target workload.

## Historical results before the fetch and cache update

The remaining performance tables describe the earlier archived design. Its label in the original measurements is `current`.

### From cycles to estimated throughput

The scalar baseline is the archived five-stage scoreboard core. The first six-stage dual-issue core is revision 9599282. The updated core adds a two-entry fetch buffer, parallel next-PC candidates, a 64-entry XOR-indexed predictor with direct cold targets and return forwarding, and a 16-iteration radix-4 divider. The width-one control disables only the younger slot on the updated core.

| Exaon design | Mapped µm² | CTS µm² | Setup / hold slack (ns) | Estimated MHz | CoreMark cycles | CoreMark / scalar at own clock | Embench / scalar at own clock |
|---|---:|---:|---:|---:|---:|---:|---:|
| Five-stage scalar | 762161 | 794838 | −1.4483 / +0.0796 | 155.08 | 1229795 | 1.000 | 1.000 |
| First dual | 780480 | 815025 | −3.7008 / +0.0829 | 114.93 | 950211 | 0.959 | 1.035 |
| Updated dual | 812469 | 848928 | −0.0530 / +0.0873 | 197.90 | 887406 | 1.768 | 1.888 |
| Optional Zba/Zbb, recompiled | 817465 | 852179 | −0.6573 / +0.0832 | 176.76 | 885043 | 1.584 | 1.761 |

Own-clock ratios multiply baseline cycles / design cycles by design MHz / baseline MHz. Embench uses the geometric mean of 19 speedups. CoreMark runs three iterations for verification only. All designs miss the 5 ns setup target. The estimates use Yosys 0.68 and OpenROAD 26Q4-4490-g51b519df38 on Nangate45 typical through CTS with placement RC. There is no routed extraction or signoff. Cell areas include two 4 KiB standard-cell caches, which dilute the percentage impact of core changes.

The first dual design's longest path ran from MEM address bit 24 to fetch PC bit 31. With fetch acceptance decoupled from MEM, the longest path now runs from fetch issue PC bit 1 to I-cache hit_next bit 25. Check this path after routing before adding another stage. The pre-extension intermediate build measured 193.15 MHz, illustrating sensitivity to mapping and placement.

### Updated dual at equal clocks

| Reference | CoreMark speedup | Embench speedup | Wins out of 20 |
|---|---:|---:|---:|
| Scalar | 1.386 | 1.479 | 20 |
| First dual | 1.071 | 1.059 | 19 |
| Width-one control | 1.189 | 1.188 | 20 |
| CVA6 RV32 | 1.325 | 1.293 | 20 |
| Ibex | 1.138 | 1.092 | 16 |
| CV32E40P | 1.330 | 1.217 | 18 |
| CV32E40X | 1.325 | 1.209 | 18 |
| SCR1 | 1.573 | 1.541 | 19 |

The table uses identical RV32IMC binaries and checks retired counts and program verification. CVA6 uses comparable caches and AXI memory. [The other four configurations](peers/README.md) use independent one-cycle memories. Peer clocks and physical areas were not measured. Ibex wins nsichneu, sglib-combined, tarfind and xgboost. Investigate instruction misses on nsichneu first.

CoreMark ID-empty cycles fell from 136698 to 78533 and mispredictions from 20535 to 16397 versus the first dual design. sglib-combined lost 0.66% throughput. On the extension-enabled core, recompiling for Zba/Zbb improves CoreMark by 0.27% and Embench by 4.41% at equal clocks. Five tests slow down (nsichneu, slre, tarfind, wikisort and xgboost). Only two workloads beat the updated default at the estimated clocks. Leave the extension off by default.

### Cache sensitivity

[Three runs per image](cache.csv) vary one cache at a time. These are equal-clock results. The larger variants have no physical estimates.

| I/D KiB | CoreMark | Embench geometric mean | Largest gains |
|---|---:|---:|---|
| 4/4 | 1.000× | 1.000× | Reference |
| 8/4 | 1.003× | 1.023× | nettle-sha256 +24.58%, nsichneu +19.83% |
| 4/8 | 1.004× | 1.030× | tarfind +21.47%, nettle-aes +18.06% |

Doubling D-cache capacity only reduces xgboost misses from 210779 to 209763. Inspect miss latency and address reuse before increasing capacity again. Keep the 4/4 configuration for peer comparisons.

## Reproduce

Run from the project root. Use an RV32-capable Clang for the optional scheduling experiment. Set RV_CLANG to its absolute path when the host default lacks RISC-V support.

```sh
make test
make test-zb
make test-cache test-l2 check-banks
make compare
python3 flows/compare/l2.py
bash flows/compare/width.sh
bash flows/compare/peers/run.sh
bash flows/compare/zb.sh
python3 flows/compare/report.py
# Use the following only with the matching archived snapshots
python3 flows/compare/report.py flows/openroad/closure.csv
python3 flows/compare/cache.py
bash flows/compare/schedule.sh
```

The merged output is under `build/compare/optimized.csv`. The historical scalar RTL was preserved locally in the measurement archive. Use the physical flow's `RTL_DIR` option for older snapshots.
