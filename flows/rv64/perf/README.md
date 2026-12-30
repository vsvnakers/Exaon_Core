# RV64 同镜像性能对比

## 跑法和口径

在仓库根目录执行 `make compare-rv64 JOBS=5`。需要完整 Git 历史、`rv32-v1.0` 标签、Bash、patch、Python 3.9+、Verilator 和 C++ 编译器。[公共脚本](../../compare/setup.sh)按仓库记录初始化 CoreMark、Embench 和 CVA6 子模块及依赖。Apple Silicon 默认使用 xPack GCC 15.2.0-1，其他平台用 `RV_PREFIX=/path/to/bin/riscv-none-elf-` 指定带 RV32/RV64 multilib 和 newlib 的同版工具链。不同版本若生成的 RV32 镜像与固定基线不同，脚本会报错。

[对比脚本](compare.sh)在临时分离工作树中取出旧版，不改动开发分支。原始日志和汇总在 `build/ipc/`，已记录的[逐项结果](results.csv)可用以下命令核对。

```sh
python3 flows/rv64/perf/report.py
cmp build/ipc/results.csv flows/rv64/perf/results.csv
```

- 新旧 RV64、两个中间版本、CVA6 和各开关配置共用每项唯一的 LP64 镜像。GCC 参数为 `-O2 -march=rv64imc -mabi=lp64 -mcmodel=medany -mstrict-align`，禁用链接松弛。CoreMark 的裸机端口只在构建目录将指针整数类型改成 `uintptr_t`。以两次 mcycle 读取之间的周期为准，minstret 在其外侧读取。每项核对 SHA-256、退休数和程序返回值。CoreMark 额外核对种子、三个子项和最终 CRC。3 次迭代只做 RTL 短测，不能作为官方跑分。
- [CVA6](../../../third_party/cva6) 固定在 `bc70d82`，基于 `fpga_linux_cv64a6` 的 ASIC、单发射、整数配置。使用两路 16 B 行、写穿、I/D 各 8 KiB，保留 8 项 PMP 和性能计数器。[包装器](../../compare/cv.sv)关闭浮点、位操作和协处理器等扩展。Exaon 顺序双发射，I/D 各 8 KiB，写穿，两路 32 B 行，尚无 PMP。
- 所有 RV64 配置接同一个 [AXI RAM 模型](../../compare/sim.cpp)，4 MiB 容量，64 位总线，读写各允许一个在途事务。地址握手后一拍返回首个读数据，后续每拍一个。模型支持 INCR 和四拍 WRAP，写在地址握手后接收数据，再给 B 应答。这里没有 DDR 行冲突或多主机争用。
- RV32 采用 `rv32-v1.0`、32 位 AXI 和 I/D 各 4 KiB。ILP32 镜像、退休数和默认周期核对 [hybrid.csv](../../compare/hybrid.csv)。跨 ABI 看完成相同程序的时间，不能用 IPC 代替吞吐。
- 分离工作树分别取出 `old`、`p0`、`p1` 和 RV32，开发目录构建 `new`。脚本核对 [上轮数据](split.csv) 中的 LP64 哈希、退休数及 `41b3cdc` 周期。中间提交用于受控对照，长延迟写后除法的保护在最终版补齐。复现需保留这些提交。

## 同频结果

| 版本 | CoreMark 周期 | 退休指令 | IPC | Embench IPC 几何平均 | 新版相对该核同频吞吐，CoreMark / Embench |
|---|---:|---:|---:|---:|---:|
| RV64 基线 `41b3cdc` | 1,581,791 | 1,023,213 | 0.6469 | 0.5999 | 1.371× / 1.364× |
| P0 `8590869` | 1,297,274 | 1,023,213 | 0.7887 | 0.7499 | 1.125× / 1.091× |
| P1 `83fcfe3` | 1,292,943 | 1,023,213 | 0.7914 | 0.7669 | 1.121× / 1.067× |
| P2 `02db57f` | 1,153,459 | 1,023,213 | 0.8871 | 0.8184 | 1.000× / 1.000× |
| CVA6 RV64 | 1,299,764 | 1,023,213 | 0.7872 | 0.7948 | 1.127× / 1.030× |
| RV32 `e7f21cb` | 851,296 | 887,137 | 1.0421 | 1.0095 | 0.738× / 0.821× |

同频吞吐比为参考核周期除以新版周期，Embench 对 19 个比值取几何平均。CoreMark 相对基线少 428,332 周期，耗时减少 27.1%，吞吐提高 37.1%。新版在 20 项中快于基线 19 项，快于 RV32 3 项。对 CVA6 的结果是 **10 胜 10 负**，平均优势受部分项目拉动。

| 负载 | 新版周期 | CVA6 周期 | 同频吞吐差 | 观察 |
|---|---:|---:|---:|---|
| nettle-aes | 3,455,614 | 4,899,743 | +41.8% | 取指空等仅占 3.2% |
| nettle-sha256 | 3,589,638 | 4,691,688 | +30.7% | 64 位共用镜像，退休数一致 |
| nsichneu | 9,649,153 | 7,361,455 | −23.7% | 35.1% 周期在等取指，关闭预测周期不变 |
| statemate | 4,106,021 | 3,226,882 | −21.4% | 数据等待占 35.9%，扩大 L1 没有改善 |
| ud | 4,205,593 | 3,464,826 | −17.6% | 444,471 次控制转移中记录了 101,762 次误预测 |

## 访存和预测分别贡献多少

1. P0 开放普通 Load/Store 与次槽整数运算或分支配对，命中数据直接进 MR。单项写缓冲保留精确写异常。CoreMark 的 `memory_wait` 从 509,705 降到 138,287 周期。同址的年轻访存等写应答后再访问缓存。
2. P1 保持容量，改成两路、32 B 行、关键字优先回填。CoreMark 从复位到退出的 AXI 读地址事务从 4,724 降至 439，但每行要传四拍，首拍延迟仅一周期时只省 4,331 周期。不能由事务数直接推算带宽。新版还把成功的 I 侧关键拍直接交给取指队列。
3. P2 用旁路后的基址提前探测 D 侧。预测元数据由 [FTQ](../../../rtl/rv64/exn_ftq64.v) 保存到退休，128 项 BTB 配两张 TAGE 表和 8 项返回栈。设计参考了香山[取指目标队列](https://docs.xiangshan.cc/projects/design/zh-cn/kunminghu-v3/frontend/FTQ/)和[分支预测](https://docs.xiangshan.cc/projects/design/zh-cn/nanhu/frontend/bp/)。本核按发射组记录，使用已解析的分支历史，不含香山的多级覆盖预测、SC 和 ITTAGE。

[计数器](ex.sv)覆盖两次 mcycle 之间。CoreMark 的双发射组从 199,231 增至 238,247。控制转移 182,627 次，误预测从 19,899 降至 12,335，取指空等从 169,263 降至 136,942 周期。`wrong` 包括方向、目标和别名错误。全部 20 项合计误预测从 1,616,256 降至 1,284,883。

新版的 164,043 次 Load 里 163,974 次通过缓存命中返回，包含翻译完成后的命中。`memory_wait` 只计数据未就绪或写缓冲阻塞 WB，降到 29,041 周期。还要计入 91,743 拍相邻 Load 依赖互锁和 49,831 拍写缓冲导致的发射推迟。事件存在重叠，不能简单相加。`reads/writes` 为整个仿真的 AXI 地址事务，`lines` 为计时窗口内的四拍读事务。

### 单项对照

在 `make compare-rv64` 之后执行 `python3 flows/rv64/perf/ablate.py`。脚本每次只在临时副本替换一个信号，检查全部 20 项的镜像、退休数和返回值。表内增益以恢复该功能为准，不可相加。

| 关闭的功能 | 对照 CoreMark 周期 | 恢复后 CoreMark / Embench 同频增益 |
|---|---:|---:|
| 转发基址改回 ID 读数 | 1,262,583 | +9.46% / +4.11% |
| 仅保留基础方向表与 BTB、RAS | 1,164,053 | +0.92% / +1.13% |
| 返回栈目标选择 | 1,157,461 | +0.35% / +0.21% |
| 整体预测 `PREDICT=0` | 1,568,764 | +36.00% / +23.45% |
| 顺序预取 `PREFETCH=0` | 1,789,295 | +55.12% / +51.08% |

`aha-mont64` 是唯一慢于基线的项目，同频吞吐回退 1.9%。基础方向表下为 2,233,124 周期、95,821 次误预测。启用 TAGE 后为 2,292,893 周期、109,993 次误预测。可以优先试验弱匹配时选择备选方向，并保留提供预测的表的训练机会。

## 读延迟与容量

只把首个读数据的延迟拉到 12 周期，保持写应答不变。已记录[逐项结果](read-12.csv)。

```sh
(
    export RV64_READ_LATENCY=12
    python3 flows/rv64/perf/run.py old p0 p1 rv32 cv new l1small l1large nopred nopref
    python3 flows/rv64/perf/report.py
    cmp build/ipc/read-12/results.csv flows/rv64/perf/read-12.csv
)
```

| 配置 | CoreMark 周期，首拍 1 / 12 周期 | Embench IPC 几何平均，首拍 1 / 12 周期 |
|---|---:|---:|
| RV64 基线 | 1,581,791 / 1,619,073 | 0.5999 / 0.5445 |
| 新版 I/D 各 4 KiB | 1,157,394 / 1,166,803 | 0.7906 / 0.7249 |
| 新版 I/D 各 8 KiB | 1,153,459 / 1,156,010 | 0.8184 / 0.7852 |
| 新版 I/D 各 16 KiB | 1,153,453 / 1,155,993 | 0.8282 / 0.8058 |
| CVA6 各 8 KiB | 1,299,764 / 1,304,493 | 0.7872 / 0.7532 |

较慢 RAM 下，新版相对 CVA6 的同频吞吐优势为 12.84% 和 4.26%。两侧从 8 增到 16 KiB 时，Embench 同频吞吐增益为 1.20% 和 2.62%。`nsichneu` 单项则为 18.6% 和 38.9%。默认保持各 8 KiB，下一步可单独扫描 I 侧，搭配 `statemate` 的写缓冲阻塞计数，判断面积应该花在何处。

## 面积与时序

使用 [ORFS](../../openroad/measure.sh) 固定镜像、Nangate45 typical 和同一 ABC 映射脚本。四核均从 5 ns 修复后的布局出发，在 4 ns 和 0.8 ns I/O 延迟下复核。RV64 的高有效同步复位参与时序，RV32 和 CVA6 的异步复位沿用 rst_n 例外。RV32 顶层包含 CLINT，RV64 仅测 CPU 到 AXI。Yosys 统计标准单元，OpenROAD 另计 SRAM、时钟树和修复单元。按布局寄生参数估算，未经详细布线、多角签核或上板验证。

| 核 | 256×32 宏 | 标准单元 µm² | 4 ns 修复后总面积 µm² | 建立 / 保持裕量 ns | 核内估频 MHz | 新版相对该核折算吞吐，CoreMark / Embench |
|---|---:|---:|---:|---:|---:|---:|
| RV64 `41b3cdc` | 32 | 159,790 | 328,832 | +0.0514 / +0.0733 | 253.26 | 1.371× / 1.364× |
| RV64 `02db57f` | 24 | 198,259 | 328,372 | +0.0503 / +0.0832 | 253.18 | 1.000× / 1.000× |
| CVA6 RV64 | 24 | 467,921 | 531,445 | +0.0441 / +0.0848 | 252.79 | 1.129× / 1.031× |
| RV32 `e7f21cb` | 8 | 282,698 | 334,548 | +0.0497 / +0.0723 | 253.14 | 0.738× / 0.821× |

[四组报告摘要](timing.csv)中的 TNS 均为零。新版重新综合、布局并修复。其余三组沿用本地可核对的原始报告，已比对 RTL 或适配器、约束和 5 ns 到 4 ns 检查点。此次布局后为兼容 Verilator 5.020，重命名了 BTB 函数的局部参数。Yosys 对该模块的两版 RTL 做等价检查，5,192 个比较点全部通过。

新版标准单元增加 24.1%。32 B 行减少了标签行数，原先的 16 个标签宏缩为 8 个，两个缓存合计仍用 16 个数据宏。计入时钟树和修复后，宏面积节省抵消了新增逻辑，总面积减少 460 µm²（0.14%）。新版总面积比 CVA6 少 38.2%，比 RV32 少 1.85%，功能配置也有差异。

折算吞吐用同频比值乘以新版和对照核的估频之比。新版相对 CVA6 快 12.86% 和 3.13%，相对 RV32 慢 26.18% 和 17.94%。不到 0.2% 的估频差异不足以判断架构频率优劣。新版 5 ns 修复后的最慢路径来自同步复位，4 ns 修复后变为 `cpu.maddr[1]` 到 `front.third[46]`。下一步可把取指队列写入与 EX 发出的暂停、恢复控制分开，重点检查 Load 紧邻使用者和分支同时出现的场景。

### RV64 额外频率试验

只对新旧 RV64 从各自的 4 ns 修复结果继续收紧到 3.5 ns（285.71 MHz），I/O 延迟同步改为 0.7 ns。两者均通过，TNS 为零。

| 版本 | 3.5 ns 修复后总面积 µm² | 建立 / 保持裕量 ns | 核内估频 MHz |
|---|---:|---:|---:|
| `41b3cdc` | 329,007 | +0.0520 / +0.0733 | 290.02 |
| `02db57f` | 328,681 | +0.0475 / +0.0832 | 289.64 |

新版最慢路径变为 `cpu.mi[12]` 到 `front.third[46]`，仍落在取指队列。两版估频仅差 0.13%。RV32 和 CVA6 没有做这一步，四核吞吐表只使用 4 ns 结果。

### 物理复测命令

复测时从根目录先执行 `make compare-rv64`。RV32 使用历史 10 ns 布局的 CTS 检查点。其余从 5 ns 开始，四组统一在通过 5 ns 后改为 4 ns 约束。CVA6 通过 Yosys 的 Slang 前端读入，临时副本中的 HPDcache 宏适配器保留位和字节掩码。Slang 对上游的几处未异步初始化信号给出警告，Yosys 的 `check -assert` 通过。最后一步用同步 SRAM 行为模型重跑 20 项，验证宏接口与原 RTL 一致，未做门级等价证明。

```sh
set -e
run=$(mktemp -d "$PWD/build/ipc/ppa.XXXXXXXX")
git worktree add --detach "$run/old-src" 41b3cdc
git worktree add --detach "$run/rv32-src" rv32-v1.0
RTL_DIR="$run/old-src/rtl" CLOCK_NS=5.0 PPA_DIR="$run/old" bash flows/openroad/measure.sh rv64
RTL_DIR="$run/rv32-src/rtl" CLOCK_NS=10 PPA_DIR="$run/rv32" bash flows/openroad/measure.sh l1-sram
git worktree remove "$run/old-src"
git worktree remove "$run/rv32-src"
bash flows/openroad/close.sh "$run/old"
bash flows/openroad/retime.sh "$run/rv32" "$run/rv325" 5.0
for core in rv64 cv64; do
    CLOCK_NS=5.0 PPA_DIR="$run/$core" bash flows/openroad/measure.sh "$core"
    bash flows/openroad/close.sh "$run/$core"
done
for core in old rv325 rv64 cv64; do
    FROM_CLOSED=1 bash flows/openroad/retime.sh "$run/$core" "$run/$core-4ns" 4.0
done
bash flows/openroad/check_rv64.sh "$run/rv64" "$run/cv64"
python3 flows/rv64/perf/timing.py "$run/old-4ns" "$run/rv64-4ns" "$run/cv64-4ns" "$run/rv325-4ns"
for core in old rv64; do
    FROM_CLOSED=1 bash flows/openroad/retime.sh "$run/$core-4ns" "$run/$core-3p5" 3.5
done
```

用 `area.rpt` 读标准单元面积，用 `close.log` 中的 `STAGE closed` 读总面积、建立和保持裕量、TNS 及核内最小时钟周期。[脚本](timing.py)以核内估频和 `1000 / (约束周期 - 最差建立裕量)` MHz 中较低者折算吞吐，计算时保持该次配置的 I/O 延迟不变。受报告舍入影响，两者末位可能不同。修复器会随目标改变门尺寸、缓冲和布线估计，表中的频率只适用于该份布局，未搜索绝对上限。若要改变 RV64 容量，在 `measure.sh rv64` 前设置 `RV64_L1_BITS=9` 或 `11`。
