# Exaon Core 上手与性能分析

开发主线是 RV64。默认系统核 P4 采用八级顺序双发射、Sv39 和 64 位 AXI。先执行 `make` 验证整数、特权和缓存路径。配置可选浮点单元和 LP64D Linux 请看 [RV64 开发与验证](../flows/rv64/README.md)。[性能报告](../flows/rv64/perf/README.md)包含 P2、P4、CVA6 和 RV32 的对照数据。

[Exaon Quasar X1](../flows/x1/README.md) 是实验性 RV64 乱序核。P19 支持单 hart RAM 上的 A 扩展，`X1_FD=1` 增加 F、D 和 Zcd。先运行 `make test-x1 test-x1-fd SEEDS=128` 检查恢复和访存。

- 用 `make bench-x1` 复测裸机整数性能，`make bench-x1-fd` 比较[原子和浮点内核](../flows/x1/README.md#原子和浮点微基准)。
- 用 `make bench-x1-system` 比较[系统与裸机的访存路径](../flows/x1/README.md#相同整数镜像下的系统核性能)。三组程序均在 M 模式执行，结果不代表 Linux 应用性能。
- 查阅[后端实验](../flows/x1/README.md#p19-后端实验)时请核对配置。82.20 MHz 来自关闭 F/D 的双宽系统 CPU，八宽整核频率仍待验证。

Quasar 也能用独立的[系统配置](../flows/x1/README.md#系统接口与复现)启动 Linux。先运行 `make test-x1-system`，再用 `make linux64-image RV64_GC=1` 生成硬浮点镜像，执行 `make test-x1-linux X1_FD=1 X1_WIDE=1`。系统核通过有序访存路径做地址转换，裸机八宽跑分使用另一套访存参数。

## RV32 兼容维护

下面的命令、硬件参数和图形示例适用于 RV32。

[共享 L2 容量与延迟实验](../flows/compare/L2.md) · [160 组实测数据](../flows/compare/l2.csv)

先用 `make doctor` 检查工具链，再跑 `make test`。如果只想看性能结论，可以直接读[同频跑分与时序报告](../flows/compare/RESULTS.md)。所有命令都从仓库根目录执行。

## RV32 SoC 和 Linux 图形演示

- `make test-vector bench-vector TOOLCHAIN=llvm` 验证[可选整数向量单元](vector.md)，包括跨页恢复及标量和向量乘加对比。
- `make test-soc` 验证四主设备、双目标交叉互连和 DMA。运行 `make bench-soc` 获取[并发与缓存对照](../flows/soc/README.md)。
- [Linux 6.6 游戏演示](../sw/linux/demo/README.md)使用 RustSBI 和 Sv32 启动，游戏直接作为用户态 PID 1 运行。运行 `make linux-image` 构建内核，再用 `make play` 启动本机查看器。SoC 默认 I/D 各 8 KiB。用 `make bench-video` 对比[软件绘制和 2D 加速](../flows/video/README.md)。
- FPGA 用户可先跑 `make test-fpga`，再按[板级接口和启动说明](../flows/fpga/README.md)连接 DDR、PCIe 桥、串口和其他外设。

## 一条指令怎样通过八级流水线

| 阶段 | 硬件在做什么 | 观察重点 |
|---|---|---|
| IF 取指 | 从 I-Cache 取指，拼接跨字的 32 位指令，展开压缩指令并预测跳转 | 8 个半字的队列和两个缓冲槽能否持续供给 PD |
| PD 预译码 | 保存取指异常，预判指令合法性、串行化和源寄存器使用情况 | 重定向时清空错误路径的两条指令 |
| ID 译码与配对 | 读寄存器，用记分牌判断操作数何时可用 | 相邻两条是否独立，第二条能否在副槽执行 |
| EX 执行 | 运算、解析分支、发起乘除法 | 预测错误时重定向，除法迭代时阻塞 |
| MEM 访存 | 处理地址翻译、缓存访问、原子操作和异常 | 缺失等待会同时阻塞两个槽 |
| MR 访存返回 | 选择同步读出的数据，完成对齐、扩展和乘法结果选择 | 直接前递到 EX，紧邻的加载依赖仍只等一拍 |
| WB 结果暂存 | 锁存两个槽的结果 | 向 ID 前递，等待有序提交 |
| COMMIT 提交 | 按程序顺序更新寄存器和退休计数 | 每周期退休 0、1 或 2 条，较老指令异常时取消年轻指令 |

**八级表示一条指令经过的阶段数，双发射表示每周期最多发出两条。** 例如 `lw a0, 0(a1)` 与紧随其后的 `addi t0, t0, 1` 可以配对。把第二条换成 `addi t0, a0, 1` 就必须等加载结果。即使两条都独立，第二条若也是加载，仍要等主槽空出来。

软件按普通 RISC-V 顺序编写，无需手动组包。编译器可以把独立运算排在加载和消费者之间。更改调度后先看总周期和退休指令数，单看 IPC 容易把多执行了指令误当成性能提高。

## 编译器和验证工具怎么选

| 任务 | 工具与配置 | 验证命令 |
|---|---|---|
| 裸机汇编和 C | RISC-V GCC 与同前缀 binutils，或 Clang、LLD、llvm-objcopy | `make doctor test TOOLCHAIN=llvm` 或下方 GCC 命令 |
| 可选位操作 | 硬件宏 `EXN_ZBA_ZBB`，C 编译目标 `rv32imac_zicsr_zifencei_zba_zbb` | `make test-zb` 同时验证关闭时的非法指令异常 |
| RTL 语法和仿真 | Verilator 5、C++17、Python 3，另用 Icarus 检查 Verilog-2005 | `make lint` 与下方 Icarus 命令 |
| CoreMark 与 Embench | 支持 RV32IMC/ILP32、含 newlib 的 GCC multilib 工具链 | `make compare`，详见[跑分环境](../flows/compare/README.md) |
| 综合与时序 | Yosys、OpenROAD，固定镜像的 Docker 脚本 | `bash flows/openroad/measure.sh` |

```sh
# GCC 前缀包括末尾的短横线。支持 RV32 的 riscv64 工具链也可以用。
make doctor test TOOLCHAIN=gcc CROSS_COMPILE=riscv64-unknown-elf-
make test-zb TOOLCHAIN=gcc CROSS_COMPILE=riscv64-unknown-elf-

# LLVM 可用 LLVM_BIN 指定工具目录，用 LLD 指定链接器文件。
make doctor test TOOLCHAIN=llvm
make test-zb TOOLCHAIN=llvm

# 两种硬件配置分别展开顶层
iverilog -g2005 -s exn_axi4_top -tnull -f rtl/filelist.f
iverilog -g2005 -DEXN_ZBA_ZBB -s exn_axi4_top -tnull -f rtl/filelist.f
```

默认软件目标为 RV32IMAC、Zicsr、Zifencei，使用 ILP32 软浮点 ABI。基础测试不依赖目标端 libc。外部工具链切换版本时指定新目录，例如 `BUILD_DIR=build/clang18`。比较套件单独使用 `RV_PREFIX`，不会随 `TOOLCHAIN=llvm` 切换。基准程序使用各核共有的 RV32IMC 指令，计时代码还使用 CSR 指令。

本轮本地验证使用 xPack GCC 15.2.0 和 Clang 23.1.7。开启扩展后，两者都从 C 代码生成了 `sh2add` 和 `rori`。部署基础版时保留基础编译参数，避免程序在没有扩展的核上触发非法指令异常。

## 从社区源码复现跑分

用 Git 克隆仓库，记录 `git rev-parse HEAD` 的结果。主仓库提交固定每个子模块的版本，可用 `git ls-tree HEAD third_party/` 查看。普通 `make test` 无需下载子模块。无需递归克隆整个 CVA6 验证环境。

```sh
make compare-deps   # 可选，预取 CVA6、CoreMark、Embench 和必要的嵌套依赖
# 非 Apple Silicon 主机请按实际路径设置工具链
# export RV_PREFIX=/opt/toolchain/bin/riscv-none-elf-
make compare
bash flows/compare/peers/run.sh  # 可选，自动拉取 Ibex、CV32E40P、CV32E40X 和 SCR1
```

复测时切回记录的主仓库提交，使用相同工具链，先核对 `build/compare/results.csv` 和[基线](../flows/compare/pipeline.csv)的 20 个镜像哈希。HPDcache 补丁只作用于构建目录的临时副本。旧版留在 `build/` 的源码不会参与新流程。

## 怎样读性能数字

- **只看发射宽度**时，在同一版 RTL 上用 `bash flows/compare/width.sh` 关闭副槽作对照。双发射的 CoreMark 和 Embench 同频收益约为 23.0% 和 21.3%。
- **比较整版设计**时，旧五级单发射与八级双发射还存在前端、预测器和除法器差异。两者同频收益分别为 44.2% 和 52.6%。
- **计入频率**时，用旧版周期数除以新版周期数，再乘以新版频率与旧版频率之比。P1 八级版 I/D 各 4 KiB 时，时钟树综合后的估算为 203.31 MHz。正式判断还需布线和寄生参数提取。
- **检查瓶颈**时，`id_empty` 是译码级无指令的周期，`mem_wait` 是等待访存的周期。一次缓存缺失可能阻塞多个周期，不能把缺失次数直接加进停顿周期。[计数器实现](../flows/compare/profile.sv)给出了分类优先级。

## 当前前端与 P1 的差异

[上一版](../flows/compare/FRONTEND.md)分开存放条件分支方向和间接跳转目标。[新版](../flows/compare/HYBRID.md)并行计算第二槽目标，增加局部历史预测，允许 L1 回填期间处理部分后续请求。I/D 各 4 KiB 时，Embench 同频吞吐量比上一版提高 2.49%，比 P1 提高 3.23%。

## 为什么流水线多了两级，面积反而少了一半？

八级版（`d5d3012`）的指令和数据缓存各有 8 KiB，整个 CPU 的面积却比各配 4 KiB 的六级版（`3a7ff42`）还小 16.2%。要理解这个结果，可以先看两版各自把缓存容量翻倍时，面积增加了多少。

| 独立 CPU | I/D 各 4 KiB | I/D 各 8 KiB | 扩容增加的面积 |
|---|---:|---:|---:|
| 六级 | 0.647 mm² | 1.170 mm² | 0.524 mm² |
| 八级 | 0.371 mm² | 0.542 mm² | 0.170 mm² |

**面积主要省在 D-Cache。** 8 KiB 数据就有 65,536 位，还没算标签。六级版要求在 MEM 当拍读出数据，这次综合用标准单元实现存储和选字逻辑。八级版把读操作分成两步，MEM 发地址，MR 接收数据、选字并扩展。这样每路都可以用紧凑的同步 SRAM 宏，节省的面积超过新增流水寄存器的开销。I/D 各 8 KiB 时，整核面积减少了 53.73%。要单独测量两级流水线的面积成本，还需固定两版的存储实现。

**多一级访存，紧邻的加载依赖为什么仍只等一拍？** 假设 L1D 命中，后面一条加法马上使用加载结果。第 3 拍，MR 把结果直接送到加法器输入，省去了等待 WB 的时间。

| 指令 | 第 1 拍 | 第 2 拍 | 第 3 拍 | 第 4 拍 |
|---|---|---|---|---|
| `lw a0, 0(a1)` | EX | MEM | MR | WB |
| `addi t0, a0, 1` | ID 等待 | ID 发射 | EX 使用 MR 前递值 | MEM |

**性能是怎么追回来的？** 刚拆成八级并改用同步 L1D 时，同频 CoreMark 下降 0.75%，Embench 下降 1.38%。允许预测不跳转的条件分支与后续 ALU 指令配对、扩大预测表，再把待执行调用的返回地址从 ID 前递给预测器后，两项最终分别提升 2.48% 和 0.20%。20 个程序中有 10 个仍然变慢。[分步实验与逐项数据](../flows/compare/EIGHT.md)记录了差异。

**单位面积吞吐量更能体现这次改动的价值。** 以 I/D 各 4 KiB 的 CoreMark 为例，按相同工作量计算：

```text
吞吐量比     = (874236 / 853048) × (203.31 / 202.74) ≈ 1.028
单位面积吞吐量比 = 1.028 × (646577 / 371447) ≈ 1.789
```

这组配置的单位面积吞吐量估算提高约 78.9%。两档最慢路径都经过取指前端，频率基本持平。面积采用 Nangate45 FakeRAM 模型，频率来自 5 ns 目标下时钟树综合和修复后的估算。尚未完成布线签核，也没有功耗数据，无法据此推算能效。

## 六级版前端与执行单元优化记录

- **取指和缓存**。I-Cache 并行读取两路数据，同一行内从第 2 个字开始也能取两个字。补行时，所需两个字到齐就可以恢复取指，后续数据继续填入缓存。D-Cache 在最后一拍返回，仍然检查整行错误。用 `make test-cache` 验证错误、背压、失效和部分写入。
- **分支预测**。JAL 直接从指令得到目标，保留调用栈训练。条件分支只有在静态预测失败时才分配表项。CoreMark 误预测数从 16,397 降至 14,345。
- **编译器**。`make compare` 后执行 `bash flows/compare/schedule.sh`。默认 Clang 相对默认 GCC 的 CoreMark 和 Embench 吞吐量分别提高 4.75% 和 4.71%，但只有 9 项更快。保留原 GCC 二进制做跨核比较，针对实际负载选择编译参数。
- **复测**。相对上一版六级双发射，同频 CoreMark 从 887,406 降至 874,236 周期，Embench 吞吐量提升 2.94%。[逐项结果](../flows/compare/pipeline.csv)和[编译器实验](../flows/compare/schedule.csv)分开记录。

### 200 MHz 时序与面积（引入可选 L2 和多 Bank SRAM 之前）

原始 CTS 后新版只有 174.26 MHz。用 `bash flows/openroad/close.sh 测量目录` 对两版执行相同的时序修复后，旧版估算 203.03 MHz，新版 202.48 MHz。新版建立和保持余量分别为 61.3 ps 和 84.2 ps，总负余量为零。按各自估算频率折算，CoreMark 和 Embench 提升 1.23% 和 2.66%，面积增加 4.27%。两者都能以 200 MHz 为布局阶段目标，布线后仍需重新验证。[物理结果](../flows/openroad/closure.csv)

## 上一版的瓶颈与实验依据

[缓存对照数据](../flows/compare/cache.csv)来自 20 个相同二进制文件，每个程序分别运行 I/D 容量为 4/4、8/4、4/8 KiB 的三种配置。其余参数相同。下表的提升均为同频结果，扩大缓存后的面积和频率待测。

| 优先级 | 证据 | 建议的小实验和验收指标 |
|---|---|---|
| 1. 取指时序 | 最差路径从 `issue_pc[1]` 到 `hit_next[25]` | 先检查地址选择、跨字和下一字命中逻辑的扇出。改动后重复相同 CTS 流程，检查 setup、hold 和 20 项周期数 |
| 2. 指令供给 | I-Cache 扩到 8 KiB 后，nsichneu 提升 19.83%，nettle-sha256 提升 24.58%，Embench 整体提升 2.26% | 先统计热点代码的组冲突，再比较小型受害者缓存和扩大容量。跟踪 `imiss`、`id_empty`、面积和时序 |
| 3. 数据访问 | D-Cache 扩到 8 KiB 后，tarfind 提升 21.47%，xgboost 仅提升 0.15%，Embench 整体提升 3.04% | 给 xgboost 分开统计补行、脏行回写和总线等待。根据地址复用情况决定是否尝试关键字优先返回 |
| 4. 编译器调度 | CoreMark 有 8.7% 的周期归入 `raw_wait`，sglib-combined 为 9.6% | 先对 GCC 和 Clang 的同一 C 内核比较反汇编、依赖距离、代码大小与总周期。保持 ABI，分开记录不同二进制的结果 |

**独立 CPU 跑分保留 4/4 KiB 作为默认对照。** 增大任一缓存对 CoreMark 的收益都不足 0.4%。

```sh
# 已完成 make compare 时可以直接执行第二行
make compare
python3 flows/compare/cache.py
```

输出为 `build/compare/cache.csv`。脚本会复核镜像哈希、退休数、程序校验结果和周期分类。更改 RTL 后请先重跑基础对照。

## P0 SRAM Bank 拆分结果

I-Cache 每路按字地址奇偶拆分，两个相邻字可以并行读取。4 KiB 配置由四个 256 × 32 位的数据存储体组成。可选的 32 KiB L2 按缓存行交错分配，四个存储体各有 512 行，每行包含 128 位数据和 17 位标签。八级版 L1 D-Cache 每路使用一个同步读、支持字节写入的存储体。详见[地址映射](architecture.md#banked-sram-organization)。

| 独立 4 KiB I-Cache | 拆分 Bank 前 | 拆分 Bank 后 |
|---|---:|---:|
| 数据数组数 | 2 | 4 |
| 每个数组的读端口 | 2 | 1 |
| MUX2_X1 单元 | 46,208 | 37,448 |
| 逻辑映射面积 µm² | 398,915 | 337,884 |

Yosys 0.68 在两版上使用相同的 Nangate45 typical 库和 ABC strash/map 流程，突发取指开启。标准单元映射面积降低 15.30%。此处用触发器和逻辑门实现存储，未使用代工厂 SRAM 宏。未布局的独立模块时序受未缓冲的高扇出网络影响，不能据此推断整核主频。本轮没有重新验证整核 200 MHz。

用 `make check-banks` 检查 Yosys 推断，用 `make test-cache test-l2` 验证存储体选择、背压和冲突。运行 `python3 flows/compare/l2.py` 后将 `build/compare/l2.csv` 与 [原始数据](../flows/compare/l2.csv) 比较，本轮 160 行结果完全相同。
