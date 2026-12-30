# RV64 P3、P4 性能与面积

RV64 是 `dev` 的主开发目标。P3 增加位操作、保护和可选硬浮点，P4 优化顺序双发射的访存路径。下面的同频对照使用相同的整数程序，FP 与 LP64D 用户态结果单列在[开发与验证](../README.md)。[原 P2 数据](p2.csv)保留在仓库中，完整旧报告可用 `git show de3822b:flows/rv64/perf/README.md` 查看。

## 同频吞吐

首个 AXI 读数据在握手后一拍返回。Embench 对 19 项分别算 IPC 和吞吐比后取几何平均。吞吐比为参考版本周期除以被测版本周期。详细计数见 [results.csv](results.csv)。

| 配置 | CoreMark 周期 | CoreMark IPC | Embench IPC | 相对 P2 同频吞吐变化，CoreMark / Embench |
|---|---:|---:|---:|---:|
| P2 `de3822b` | 1,153,459 | 0.8871 | 0.8184 | 基线 |
| **P4 默认** | **1,115,209** | **0.9175** | **0.8374** | **+3.43% / +2.32%** |
| P4 同拍 Load 旁路 | 1,027,925 | 0.9954 | 0.8639 | +12.21% / +5.56% |
| CVA6 RV64 | 1,299,764 | 0.7872 | 0.7948 | −11.26% / −2.89% |
| RV32 `e7f21cb` | 851,296 | 1.0421 | 1.0095 | 不同 ABI |

P4 默认版跑完 CoreMark 少用 38,250 拍。20 项中 15 项快于 P2，11 项快于 CVA6。相对 CVA6 的同频吞吐提高 **16.55% 和 5.35%**。相对 RV32 的同频吞吐仍低 23.67% 和 16.05%。CoreMark 在 RV32 上退休 887,137 条，在所有 RV64 配置上退休 1,023,213 条。跨 ABI 只能用完成时间比较。

| 项目 | P4 默认周期 | 相对 P2 | 相对 CVA6 | 观察 |
|---|---:|---:|---:|---|
| nsichneu | 8,459,042 | +14.07% | −12.98% | 取指空等从 338.7 万拍降到 264.8 万拍 |
| nettle-aes | 3,350,520 | +3.14% | +46.24% | 取指空等占 3.4% |
| slre | 3,692,756 | −1.68% | −11.01% | 数据等待占 15.8% |
| statemate | 4,169,291 | −1.52% | −22.60% | 数据等待占 34.7%，值得优先检查写应答 |

### IPC 变化的来源

- [写缓冲](../../../rtl/rv64/exn_store64.v)从一项增至四项。M 模式普通 RAM 写可在等待 B 时接收后续写，条件分支可以继续执行，退休依旧按序。错误 B 会撤销故障写及年轻组。CoreMark 的 `deferred` 从 49,831 拍降至 8,672 拍。双发射组从 238,247 变为 238,244，误预测从 12,335 变为 12,380。
- 同地址读取按字节选取最新写入值。Load 紧邻 Store 时可以直接转发存数。默认其他紧邻依赖仍等 MR，CoreMark 的 `load_use` 为 91,636 拍。打开 `LOAD_BYPASS=1` 可把命中数据送入同拍 EX，同频比默认版快 8.49% 和 3.17%。该路径包含写缓冲选择、对齐和执行逻辑。
- [计数器](ex.sv)覆盖两次 mcycle 读取之间。`deferred` 排除了同时发生的 `memory_wait`。`held` 统计 WB 等写应答，取指、访存和相关性事件可重叠。`lines` 计窗口内的外部读行事务，`reads/writes` 计全程 AXI 地址事务。P2 和 P4 每行拍数不同。

用 [ablate.py](ablate.py) 在临时副本单独关闭一个功能，再恢复，测得的同频增益如下。各项有相互影响，无法相加。

| 恢复的功能 | CoreMark | Embench |
|---|---:|---:|
| EX 用前递后的地址基址探测 L1D | +9.77% | +4.43% |
| 在基础方向表上启用两张 TAGE 表 | +0.97% | +1.09% |
| 返回栈目标选择 | +0.36% | +0.21% |
| 完整预测，相对 `PREDICT=0` | +37.11% | +22.95% |
| 取指预取，相对 `PREFETCH=0` | +58.67% | +53.13% |

### 编译器是否用上了位操作

固定 P4 默认硬件，将 GCC 的目标改成 `rv64imc_zba_zbb_zbs`，验收标准仍是每项程序的自检和 CRC。[单独的 20 项结果](bitmanip.csv)显示 CoreMark 从 1,115,209 拍降至 1,057,534 拍，退休数从 1,023,213 降至 916,424。IPC 由 0.9175 降至 0.8666，完成速度却提高了 5.45%。Embench 同频吞吐提高 5.89%，其中 `depthconv` 提高 19.17%。这些变化包含编译器选指、指令布局、配对和缓存行为的影响，独立于同镜像对照。

## 缓存容量与读延迟

对照[首拍延迟 12 周期](read-12.csv)，只改变读延迟，后续数据仍每拍一笔。P4 默认相对 P2 快 3.47% 和 4.31%，相对 CVA6 快 16.76% 和 8.76%。

| 配置 | CoreMark 周期，首拍 1 / 12 | Embench IPC，首拍 1 / 12 |
|---|---:|---:|
| P2 各 8 KiB，32 B 行 | 1,153,459 / 1,156,010 | 0.8184 / 0.7852 |
| P4 各 8 KiB，64 B 行 | 1,115,221 / 1,117,243 | 0.8285 / 0.8026 |
| P4 各 16 KiB，默认 | 1,115,209 / 1,117,209 | 0.8374 / 0.8191 |
| P4 各 32 KiB | 1,115,209 / 1,117,209 | 0.8518 / 0.8495 |
| P4 各 16 KiB 加 L2/L3 | 1,116,352 / 1,117,529 | 0.8355 / 0.8354 |
| 同上，启用下一行预取 | 1,115,607 / 1,116,198 | 0.8355 / 0.8354 |
| CVA6 各 8 KiB，16 B 行 | 1,299,764 / 1,304,493 | 0.7948 / 0.7532 |

每侧从 16 KiB 增至 32 KiB 时只有四项获益，Embench 同频增益分别为 1.72% 和 3.70%。带预取的 256 KiB 私有 L2 和 2 MiB 共享 L3 相对直连 AXI，在低延迟模型下慢 0.22%，在 12 拍模型下快 1.99%。外层缓存需要先查表再返回完整行，直接连接的 L1 可以在收到关键拍后提前恢复。默认保留直连，两级外层缓存由 [exn_cluster64](../../../rtl/rv64/exn_cluster64.sv) 提供。

### 大工作集

[单独的测试程序](working_set.c)对每条 64 B 缓存行读取一个 64 位值，遍历四次，检查累加结果、镜像 SHA-256 和退休数。外层有效位复位清扫在定时区间前完成。表中为顺序读取周期，[完整结果](working-set.csv)还覆盖 8 KiB 和步长为 997 行的访问。

| 工作集 | 首拍延迟 | 直连 | L2/L3 | L2/L3 加预取 | 加预取后相对直连吞吐 |
|---|---:|---:|---:|---:|---:|
| 128 KiB | 12 | 180,274 | 139,324 | 115,137 | 1.57× |
| 512 KiB | 1 | 426,024 | 532,530 | 459,954 | 0.93× |
| 512 KiB | 12 | 786,483 | 622,653 | 509,760 | 1.54× |

512 KiB 顺序读取的外部行事务由 32,769 降至 8,194。在 12 拍模型下周期减少 35.18%。这个合成用例没有多设备争用。另有[并发测试](../../../tb/exn_outer64_random_tb.sv)让 CPU 和设备各提交 4,096 笔请求，检查乱序命中、按序返回、背压及错误重试。外层可跟踪四条缺失，CPU 仍只有一笔在途需求读。

## 复现方法

需要 Git 历史、`rv32-v1.0` 标签、Bash、patch、Python 3.9+、Verilator、C++ 编译器，以及带 RV32/RV64 multilib 和 newlib 的 xPack GCC 15.2.0-1。Apple Silicon 可由[公共脚本](../../compare/setup.sh)安装工具链。其他平台将同版工具加入 PATH 并执行 `export RV_PREFIX=riscv-none-elf-`。[对比脚本](compare.sh)用临时分离工作树构建历史版本。P0、P1、P2 的提交分别为 `8590869`、`83fcfe3`、`de3822b`。

```sh
make compare-rv64 JOBS=5
cmp build/ipc/results.csv flows/rv64/perf/results.csv
python3 flows/rv64/perf/ablate.py
bash flows/compare/programs.sh rv64-b
python3 flows/rv64/perf/run.py bitmanip
cmp build/ipc/bitmanip.csv flows/rv64/perf/bitmanip.csv
(
    export RV64_READ_LATENCY=12
    python3 flows/rv64/perf/run.py old p0 p1 p2 new rv32 cv nopred nopref l1small l1large bypass nostream cluster
    python3 flows/rv64/perf/report.py
    cmp build/ipc/read-12/results.csv flows/rv64/perf/read-12.csv
)
make bench-rv64-cache
cmp build/ipc/working-set/results.csv flows/rv64/perf/working-set.csv
```

- 各 RV64 配置和 CVA6 共用每项唯一的 LP64 裸机镜像。使用 `-O2 -march=rv64imc -mabi=lp64 -mcmodel=medany -mstrict-align`，禁用链接松弛。核对哈希、退休数、程序状态和 CRC，重查历史周期。CoreMark 额外校验种子、三个子项及最终 CRC，三次迭代仅用于 RTL 短测。RV32 使用独立 ILP32 镜像，按 [hybrid.csv](../../compare/hybrid.csv) 核对。
- [CVA6](../../../third_party/cva6) 固定在 `bc70d82`，基于 `fpga_linux_cv64a6` 的 ASIC 单发射整数配置，8 项 PMP。[包装器](../../compare/cv.sv)关闭浮点、位操作和协处理器。P4 为顺序双发射、16 项 PMP，启用位操作，关闭 F/D。各自的缓存组织和容量见上表。
- [AXI RAM](../../compare/sim.cpp) 容量 4 MiB，读写各允许一笔在途事务，支持 INCR 和 WRAP。写地址握手后收数据，再给 B 应答。RV64 使用 64 位 AXI，RV32 使用 32 位 AXI 和各 4 KiB L1。没有模拟 DDR 行冲突或其他主设备争用。

## 面积与时序

Nangate45 typical，4 ns 时钟，I/O 延迟 0.8 ns。RV64 测到 `exn_axi64` 的 AXI 接口，包含位操作、PMP 和 L1，未计入 CVFPU、外层缓存或 SoC 外设。RV32 顶层含 CLINT。RV64 同步复位参与时序，CVA6 和 RV32 沿用异步复位例外。使用时钟树综合后的布局寄生估计，尚未详细布线、多角签核或上板测量。

| 核 | 256×32 宏 | 标准单元 µm² | 修复后总面积 µm² | 建立 / 保持裕量 ns | 核内估频 MHz |
|---|---:|---:|---:|---:|---:|
| P2 | 24 | 198,259 | 328,372 | +0.0503 / +0.0832 | 253.18 |
| **P4 默认** | **40** | **247,330** | **461,964** | **+0.0459 / +0.0608** | **252.90** |
| CVA6 RV64 | 24 | 467,921 | 531,445 | +0.0441 / +0.0848 | 252.79 |
| RV32 | 8 | 282,698 | 334,548 | +0.0497 / +0.0723 | 253.14 |

以上四项均达到 250 MHz 目标，TNS 为零。[原始摘要](timing.csv)按各自估频折算吞吐。P4 默认版相对 P2 提高 3.32% 和 2.20%，相对 CVA6 提高 16.60% 和 5.40%。各核估频差异不到 0.2%，只表示都满足这组约束。P4 默认最慢路径从访存地址 `cpu.maddr[2]` 到预测器目标表 `cpu.ftq.predictor.targets[102][14]`，另一路到 `cpu.pc[31]`。下一步优先拆开访存等待与前端预测表写使能。

P4 默认比 P2 增加 133,592 µm²（40.68%），比 CVA6 少 13.07%。L1 加倍后多用 16 个数据宏，按每个 78.66 × 64.40 µm 计算，增加约 81,051 µm²，占面积增量的 60.67%。标准单元单独增加 24.75%，其中包含位操作、PMP、写缓冲及预测队列的变化。没有对每个模块单独做面积归因。

P4 重新综合和布局。P2、CVA6 与 RV32 沿用可复核的原有检查点。P2 布局源码仅有 BTB 函数的局部参数改名差异，Yosys 已证明 5,192 个比较点等价。P4 与 CVA6 的 SRAM 宏适配器均使用同步存储行为模型复跑了 20 项，周期及程序校验结果与原 RTL 一致。

### 同拍旁路的时序代价

`LOAD_BYPASS=1` **未通过 4 ns**。40 个宏，标准单元 247,263 µm²，总面积 462,677 µm²。建立裕量 −1.4853 ns，保持裕量 +0.0682 ns，TNS −12,755.87 ns。最大延时路径从 `stores.front[0]` 到 `cpu.ftq.predictor.targets[98][5]`。写缓冲数据选择和同拍执行结果会影响前端控制。

旁路版要追平默认版，需要达到约 233.1 MHz（CoreMark）和 245.1 MHz（Embench）。该布局的核内估频仅 182.31 MHz，按此估算吞吐分别低 21.79% 和 25.63%。这是未收敛布局的折算结果，未按更低目标频率重新布局。默认保留 `LOAD_BYPASS=0` 和专用 Load 到 Store 数据转发。下一步优先验证对简单整数消费者的选择性转发，避免把写缓冲匹配和同拍分支重定向串起来。

### 物理复测

先完成 `make compare-rv64`。用 [measure.sh](../../openroad/measure.sh) 固定的 ORFS 镜像。P2、默认 P4 和 CVA6 从 5 ns 修复后的检查点收紧至 4 ns，RV32 从 10 ns 的 CTS 检查点开始。旁路实验直接以 4 ns 布局。不同布局起点会影响结果。

```sh
set -e
run=$(mktemp -d "$PWD/build/ipc/ppa.XXXXXXXX")
git worktree add --detach "$run/p2-src" de3822bd9c8dff92d8c310ec361420dea636d379
git worktree add --detach "$run/rv32-src" rv32-v1.0
RTL_DIR="$run/p2-src/rtl" CLOCK_NS=5.0 PPA_DIR="$run/p2" bash flows/openroad/measure.sh rv64
RTL_DIR="$run/rv32-src/rtl" CLOCK_NS=10 PPA_DIR="$run/rv32" bash flows/openroad/measure.sh l1-sram
git worktree remove "$run/p2-src"
git worktree remove "$run/rv32-src"
bash flows/openroad/close.sh "$run/p2"
bash flows/openroad/retime.sh "$run/rv32" "$run/rv325" 5.0
for core in rv64 cv64; do
    CLOCK_NS=5.0 PPA_DIR="$run/$core" bash flows/openroad/measure.sh "$core"
    bash flows/openroad/close.sh "$run/$core"
done
for core in p2 rv325 rv64 cv64; do
    FROM_CLOSED=1 bash flows/openroad/retime.sh "$run/$core" "$run/$core-4ns" 4.0
done
bash flows/openroad/check_rv64.sh "$run/rv64" "$run/cv64"
RV64_LOAD_BYPASS=1 CLOCK_NS=4.0 PPA_DIR="$run/bypass" bash flows/openroad/measure.sh rv64
bash flows/openroad/close.sh "$run/bypass"
python3 flows/rv64/perf/timing.py "$run/p2-4ns" "$run/rv64-4ns" "$run/cv64-4ns" "$run/rv325-4ns" --bypass "$run/bypass"
```

Yosys 的 `area.rpt` 只计标准单元，OpenROAD 的 `close.log` 在 `STAGE closed` 后报告含 SRAM、时钟树和修复单元的总面积、最差建立和保持裕量、TNS 及核内最小时钟周期。[汇总脚本](timing.py)校验顶层、容量、镜像、目标周期和旁路配置，将核内估频与 `1000 / (目标周期 − 最差建立裕量)` MHz 中的较小者用于吞吐折算。本次包含 `--bypass` 的命令会写出 `build/ipc/timing.csv` 并返回非零状态，原因是旁路版时序未达标。去掉该选项可单独检查其余四个配置。改变时钟约束会改变修复策略，估频仅适用于当前布局和 I/O 延迟。
