# RV64 同镜像性能对比

## 跑法和口径

在仓库根目录执行 `make compare-rv64 JOBS=5`。需要完整 Git 历史、`rv32-v1.0` 标签、Bash、patch、Python 3.9+、Verilator 和 C++ 编译器。[公共脚本](../../compare/setup.sh)按仓库记录初始化 CoreMark、Embench 和 CVA6 子模块及依赖。Apple Silicon 默认使用 xPack GCC 15.2.0-1，其他平台用 `RV_PREFIX=/path/to/bin/riscv-none-elf-` 指定带 RV32/RV64 multilib 和 newlib 的同版工具链。不同版本若生成的 RV32 镜像与固定基线不同，脚本会报错。

[对比脚本](compare.sh)在临时分离工作树中取出旧版，不改动开发分支。原始日志和汇总在 `build/ipc/`，已记录的[逐项结果](results.csv)可用以下命令核对。

```sh
python3 flows/rv64/perf/report.py
cmp build/ipc/results.csv flows/rv64/perf/results.csv
```

- 旧 RV64、当前 RV64、CVA6 和各开关配置共用每项唯一的 LP64 镜像。GCC 参数为 `-O2 -march=rv64imc -mabi=lp64 -mcmodel=medany -mstrict-align`，禁用链接松弛。CoreMark 的裸机端口只在构建目录将指针整数类型改成 `uintptr_t`。以两次 mcycle 读取之间的周期为准，minstret 在其外侧读取。每项核对 SHA-256、退休数和程序返回值。CoreMark 额外核对种子、三个子项和最终 CRC。3 次迭代只做 RTL 短测，不能作为官方跑分。
- [CVA6](../../../third_party/cva6) 固定在 `bc70d82`，基于 `fpga_linux_cv64a6` 的 ASIC、单发射、整数配置。两侧各 8 KiB、两路、16 B 行、写穿，保留 8 项 PMP 和性能计数器。[包装器](../../compare/cv.sv)关闭浮点、位操作和协处理器等扩展。Exaon 顺序双发射，两侧直映、8 B 行、写穿，暂未实现 PMP。两者的 LSU、缓存相联度、行宽和写缓冲不同。
- 三颗 RV64 核接同一个 [AXI RAM 模型](../../compare/sim.cpp)，4 MiB 容量，64 位总线，读写各允许一个在途事务。地址握手后一拍返回首个读数据，后续每拍一个。Exaon 自身仍串行处理总线事务。这里没有 DDR 延迟和多主机争用。
- RV32 使用 `rv32-v1.0` 的 32 位 AXI、I/D 各 4 KiB 和原有突发配置。ILP32 镜像、退休数和周期逐项核对 [hybrid.csv](../../compare/hybrid.csv)。它给出相同程序的完成时间参考，跨 ABI 的 IPC 还受编译器生成的指令序列影响。

## 周期、IPC 和同频吞吐

| 核 | CoreMark 周期 | 退休指令 | IPC | Embench IPC 几何平均 | 新版相对该核同频吞吐，CoreMark / Embench |
|---|---:|---:|---:|---:|---:|
| RV64 `dcd94a4` | 8,406,383 | 1,023,213 | 0.1217 | 0.1221 | 5.314× / 4.915× |
| RV64 分离 L1 | 1,581,791 | 1,023,213 | 0.6469 | 0.5999 | 1.000× / 1.000× |
| CVA6 RV64 | 1,299,764 | 1,023,213 | 0.7872 | 0.7948 | 0.822× / 0.755× |
| RV32 `e7f21cb` | 851,296 | 887,137 | 1.0421 | 1.0095 | 0.538× / 0.601× |

同频吞吐比按各参考核周期除以新版周期计算。Embench 使用 19 个单项比值的几何平均。新版 20 项全部快于旧 RV64，在 `aha-mont64` 和 `nettle-sha256` 两项快于 CVA6。在 `aha-mont64` 上，RV32 需执行约 498 万条指令，RV64 约 213 万条，能看到 64 位运算缩短动态指令流的效果。

## 香山前端思路与实测收益

香山的 [FTQ](https://docs.xiangshan.cc/projects/design/zh-cn/kunminghu-v3/frontend/FTQ/) 暂存预测目标和后续训练信息，[I-Cache](https://docs.xiangshan.cc/projects/design/zh-cn/kunminghu-v3/frontend/ICache/) 允许预取流水在消费受阻时继续推进。这里借鉴了预取与消费分离、预测目标先行探测和重定向恢复。Exaon 的三拍队列保存指令数据和异常，32 项 BTB 在 EX 解析后延迟一拍训练。当前没有完整的 FTQ、提交时预测器训练、多级覆盖预测或乱序后端。

| 单独改变一项 | CoreMark 周期 | 恢复默认配置的同频吞吐比，CoreMark / Embench |
|---|---:|---:|
| 关闭 BTB `PREDICT=0` | 1,946,764 | 1.231× / 1.176× |
| 关闭顺序预取 `PREFETCH=0` | 2,183,687 | 1.381× / 1.394× |
| I/D 各 4 KiB，`L1_BITS=9` | 1,622,327 | 1.026× / 1.051× |
| I/D 各 16 KiB，`L1_BITS=11` | 1,581,783 | 1.000× / 0.981× |

默认 `L1_BITS=10`，I/D 各 8 KiB。上述单项贡献存在交互，不能相加。关闭预取仍允许跨拍取指所需的第二拍。对比旧版时还包含分离 I/D、读寄存器前移、配对过滤、乘法分拍、提前读 D 侧和写穿命中更新等变化。

[仿真计数器](ex.sv)只覆盖 mcycle 测量窗口，`pairs` 记录有效双发射组，`branches` 包括直接和间接跳转，`wrong` 包括目标错误和别名误预测，`memory_wait` 统计数据请求等待，`fetch_empty` 统计请求取指但窗口未就绪的周期。事件用于定位瓶颈，无法直接相加推算可节省周期。

- CoreMark 有 199,231 组双发射，数据等待 509,705 周期，占 32.2%。`statemate` 的数据等待达 54.6%，容量从 8 KiB 加到 16 KiB 没有收益。下一步优先做命中 Load 返回旁路，分离普通 RAM 写和 MMIO、原子指令的等待。若采用写缓冲，需保留精确写错误和同址先写后读的转发或阻塞。
- `nsichneu` 有 45.0% 的周期等待取指，关闭 BTB 后周期不变，I/D 各 16 KiB 时同频快 24.6%。应先分开扫描 I 侧容量和相联度，再评估更长缓存行、关键字优先回填和增加预测表容量。

## 读延迟和缓存容量

已编译完默认测试时，可在子 Shell 重跑同一批二进制。只把首个读数据的延迟拉到 12 周期，写应答不变。结果保存在 `build/ipc/read-12/`。

```sh
(
    export RV64_READ_LATENCY=12
    python3 flows/rv64/perf/run.py old rv32 cv new l1small l1large nopred nopref
    python3 flows/rv64/perf/report.py
)
```

| RV64 每侧 L1 | 数据和标签宏合计 | Yosys 标准单元 µm² | 初始布局含宏面积 µm² | CoreMark 周期，首拍 1 / 12 周期 |
|---|---:|---:|---:|---:|
| 4 KiB | 16 | 149,157 | 230,208 | 1,622,327 / 1,745,459 |
| 8 KiB | 32 | 159,790 | 321,893 | 1,581,791 / 1,619,073 |
| 16 KiB | 64 | 182,126 | 506,331 | 1,581,783 / 1,619,043 |

首拍延迟拉长后，新版 CoreMark 周期增加 2.36%，Embench 周期几何平均增加 10.17%。CVA6 分别增加 0.36% 和 5.53%。新版 I/D 各从 4 增至 8 KiB 时，Embench 同频吞吐增益由 5.12% 扩大到 12.50%。继续增至 16 KiB 可再得 5.74%，但初始布局含宏面积增加 57.3%。因此保留各 8 KiB 的默认配置。4 和 16 KiB 的面积只量到初始布局，不能与下一表的修复后面积混用。

## 面积与时序

使用 [ORFS](../../openroad/measure.sh) 固定镜像、Nangate45 typical、同一 ABC 脚本、5 ns 目标时钟和 1 ns I/O 延迟。RV64 的高有效同步复位参与时序，RV32 和 CVA6 的异步复位沿用 rst_n 例外。RV32 顶层包含 CLINT，RV64 仅测 CPU 到 AXI。Yosys 统计标准单元，OpenROAD 另计 SRAM、时钟树和修复单元。按布局寄生参数估算，未经详细布线、多角签核或上板验证。

| 核 | 256×32 宏 | Yosys 标准单元 µm² | 修复后总面积 µm² | 建立 / 保持裕量 ns | 估频 MHz |
|---|---:|---:|---:|---:|---:|
| RV64 `dcd94a4` | 8 | 136,606 | 182,664 | +0.0477 / +0.0505 | 201.93 |
| RV64 分离 L1 | 32 | 159,790 | 328,776 | +0.0681 / +0.0733 | 202.76 |
| CVA6 RV64 | 24 | 467,921 | 530,434 | +0.0519 / +0.0848 | 202.10 |
| RV32 `e7f21cb` | 8 | 282,698 | 334,325 | +0.0531 / +0.0723 | 202.14 |

5 ns 下四组 TNS 均为零。旧 RV64 在以前的 10 ns 约束下估频 164.63 MHz，改为 5 ns 重新修复后达到 201.93 MHz。相对这条可比基线，新版估频提高 0.41%，标准单元面积增加 17.0%，总面积增加 80.0%。24 个新增宏约占面积增量的 83%。新版最慢路径从 `cpu.maddr[1]` 到 `front.third[48]`。下一步可以把 Load 返回的移位、操作数旁路和取指队列写使能分开检查。

CVA6 综合网表包含 147,774 个常量驱动单元，OpenROAD 执行 `repair_tie_fanout` 后按实际负载重新生成 360 个。比较整核面积应优先看修复后的总面积，不能直接把原始 Yosys 面积与 SRAM 宏面积相加。修复前 CVA6 的最长路径从 Scoreboard 提交指针到通用性能计数器，修复后终点变成 Scoreboard 表项。新版 Exaon 含宏面积比这套 CVA6 小 38.0%。

按各自估频运行，假定内存延迟仍为相同周期数，新版对旧 RV64 的 CoreMark 和 Embench 吞吐分别为 5.34×、4.93×，对 CVA6 为 0.824×、0.757×，对 RV32 为 0.540×、0.603×。计算方法为同频吞吐比乘以新版与参考核的估频之比。

额外用 CVA6 同一 CTS 检查点分别按 7.5 ns、6.25 ns 和 5 ns 修复，三次都通过，估频依次为 142.14、161.67 和 202.10 MHz。工具会根据目标时钟调整门尺寸和扇出，仅凭 5 ns 单点无法确定设计极限。

### 4 ns 约束复测

以每颗核已经通过 5 ns 的 `closed.odb` 为起点，改成 4 ns 和 0.8 ns I/O 延迟，再做同一轮建立、保持修复及布局检查。表中列的是各自最终布局的时序估计。修复目标会影响估频，250 MHz 是这次测试的最高目标，未搜索全局上限。

| 核 | 修复后总面积 µm² | 建立 / 保持裕量 ns | TNS ns | 估频 MHz |
|---|---:|---:|---:|---:|
| RV64 `dcd94a4` | 183,806 | +0.0327 / +0.0505 | 0 | 252.06 |
| RV64 分离 L1 | 328,832 | +0.0514 / +0.0733 | 0 | 253.26 |
| CVA6 RV64 | 531,445 | +0.0441 / +0.0848 | 0 | 252.79 |
| RV32 `e7f21cb` | 334,548 | +0.0497 / +0.0723 | 0 | 253.14 |

相对旧 RV64，新版总面积增加 78.9%，估频提高 0.48%，按估频折算 CoreMark 和 Embench 吞吐分别为 5.34× 和 4.94×。相对 CVA6，面积小 38.1%，按估频折算吞吐分别低 17.7% 和 24.4%。相对 RV32，面积小 1.71%，折算吞吐分别低 46.2% 和 39.8%。新版从 5 ns 改为 4 ns 只增加 56 µm²，关键路径从 `cpu.ex[38]` 到取指队列 `front.third[48]`。后续可优先缩短执行级控制对队列写入的影响。

### 物理复测命令

复测时从根目录先执行 `make compare-rv64`。下面的命令用旧版 10 ns 布局的 CTS 检查点在 5 ns 下重新修复。新版与 CVA6 从 5 ns 开始布局。四组统一使用 5 ns 约束进行最终修复。CVA6 通过 Yosys 的 Slang 前端读入，临时副本中的 HPDcache 宏适配器保留位和字节掩码。Slang 对上游的几处未异步初始化信号给出警告，Yosys 的 `check -assert` 通过。最后一步用同步 SRAM 行为模型重跑 20 项，验证宏接口与原 RTL 一致，未做门级等价证明。

```sh
set -e
run=$(mktemp -d "$PWD/build/ipc/ppa.XXXXXXXX")
git worktree add --detach "$run/old-src" dcd94a4
git worktree add --detach "$run/rv32-src" rv32-v1.0
RTL_DIR="$run/old-src/rtl" CLOCK_NS=10 PPA_DIR="$run/old" bash flows/openroad/measure.sh rv64
RTL_DIR="$run/rv32-src/rtl" CLOCK_NS=10 PPA_DIR="$run/rv32" bash flows/openroad/measure.sh l1-sram
git worktree remove "$run/old-src"
git worktree remove "$run/rv32-src"
bash flows/openroad/retime.sh "$run/old" "$run/old5" 5.0
bash flows/openroad/retime.sh "$run/rv32" "$run/rv325" 5.0
for core in rv64 cv64; do
    CLOCK_NS=5.0 PPA_DIR="$run/$core" bash flows/openroad/measure.sh "$core"
    bash flows/openroad/close.sh "$run/$core"
done
bash flows/openroad/retime.sh "$run/cv64" "$run/cv160" 6.25
bash flows/openroad/retime.sh "$run/cv64" "$run/cv7" 7.5
for core in old5 rv325 rv64 cv64; do
    FROM_CLOSED=1 bash flows/openroad/retime.sh "$run/$core" "$run/$core-4ns" 4.0
done
bash flows/openroad/check_rv64.sh "$run/rv64" "$run/cv64"
```

用 `area.rpt` 读标准单元面积，用 `close.log` 中的 `STAGE closed` 读总面积、建立和保持裕量、TNS 及核内最小时钟周期。含接口估频取 `1000 / (约束周期 - 最差建立裕量)` MHz，计算时保持该次配置的 I/O 延迟不变。绝对频率只是典型角估计。若要改变 RV64 容量，在 `measure.sh rv64` 前设置 `RV64_L1_BITS=9` 或 `11`。
