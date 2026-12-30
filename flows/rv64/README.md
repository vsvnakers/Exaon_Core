# RV64IMAC 与 Sv39

`dev` 上的 RV64 单核系统可以运行 OpenSBI、Linux 6.6 和一个静态 LP64 用户程序。RV32 默认构建、SoC、FPGA、向量和图形路径保持独立。历史版本见 [rv32-v1.0](../../docs/versions.md)。

## 从仓库根目录复现

```sh
make docker-rv64          # 整数差分和特权系统用例
make linux64-image        # OpenSBI、内置 Buildroot initramfs 的 Image、DTB
make docker-test-linux64  # 在 Verilator 上运行 RV64 SoC
```

宿主机需要 Bash、Make、curl、shasum 和 Docker。首次构建需要联网。[源文件清单](../../sw/linux/rv64/sources.txt)固定六项下载的 SHA256。Linux 包与 RV32 共用 `build/os/linux.tar.xz`，其余输入和镜像位于 `build/rv64/os/`。Dockerfile 固定 Ubuntu 24.04 基础镜像，APT 软件包随软件源更新。固件和内核使用宿主架构的 Linux 容器，Buildroot 的 Bootlin 工具需要 linux/amd64，Apple Silicon 上要启用 amd64 模拟。工具镜像和下载就绪后，构建容器及仿真容器均关闭网络。

已有镜像时，`RV64_ROOT_IMAGE=exaon64-rootfs:dev RV64_BUILD_IMAGE=exaon64-firmware:dev make linux64-image` 跳过工具镜像构建。宿主机有 Verilator 时可用 `make test-linux64`，指定 `RV64_IMAGES` 可选择其他镜像目录。已有交叉工具链和 qemu-riscv64 时也可以直接运行快速测试。

```sh
make test-rv64 test-rv64-system TOOLCHAIN=gcc RV_PREFIX=riscv-none-elf-
make test-rv64 test-rv64-system TOOLCHAIN=llvm LLVM_BIN=/usr/lib/llvm-18/bin
verilator --lint-only -Wall --top-module exn_soc64 -f rtl/rv64/filelist.f -f rtl/rv64/soc.f
iverilog -g2005 -tnull -s exn_soc64 -f rtl/rv64/filelist.f -f rtl/rv64/soc.f
make check-banks
```

## P1 至 P4 的实现范围

1. [整数核](../../rtl/rv64/exn_core64.v)采用 IF、PD、ID、EX、MEM、MR、WB、COMMIT 八级顺序流水线。两条指令配对时，第一条限简单整数运算，第二条可做简单整数运算或条件分支。保守过滤 RAW 和 WAW，两个槽都可旁路。非法尾指令单独重放，已提交的头指令不会重复执行。乘法仍为组合逻辑，除法迭代执行。裸核默认 `PRIV=0`，遇陷入时停机供差分检查。
2. [AXI4 顶层](../../rtl/rv64/exn_axi64.v)启用特权处理。取指、数据和页表遍历共享一个在途事务。64 位小端单拍传输，固定 ID 0，AW 和 W 可独立握手。地址从 `0x80000000` 起按可缓存 RAM 处理，低地址数据访问保留原始字节地址和宽度。统一直映缓存为 512 行 × 8 B，写穿，写应答时使对应索引失效，包括 AMO 冷缺失刚回填的行。支持 W/D 的 LR、SC 和 AMO。原子性限定单 hart 独占 RAM，未实现 AXI 独占事务或外部写入监听。
3. [特权逻辑](../../rtl/rv64/exn_priv64.v)实现启动所用的 M/S/U CSR、异常和中断委托、返回指令及周期和退休计数。Sv39 硬件遍历支持 4 KiB、2 MiB、1 GiB 叶子，16 项直映 TLB 按 4 KiB 子页缓存。SATP 写入和 SFENCE.VMA 全量失效。缺 A 位或写缺 D 位时报告页故障。尚无 PMP、浮点、RVV 或完整 ISA 合规认证。
4. [SoC](../../rtl/rv64/exn_soc64.v)接入 64 位 CLINT、单源双上下文 PLIC 和 16550 兼容 UART。仿真器只提供外部启动 ROM、128 MiB RAM、AXI 应答和串口观察。UART 为字节流接口。仿真配置的 MTIME 每 250 周期加一，上板时需按实际时钟调整分频和[设备树](../../sw/dts/exaon64.dts)。

| 地址 | 用途 |
|---|---|
| `0x1000` | ROM 设置 hart 0 和 DTB 指针，跳至固件 |
| `0x02000000`、`0x0c000000`、`0x10000000` | CLINT、PLIC、UART |
| `0x80000000` | OpenSBI 1.5.1 fw_jump.bin |
| `0x80200000` | Linux 6.6 Image |
| `0x87000000` | board.dtb |

Buildroot 2025.02.1 执行 `target-finalize`，由 [target.sh](../../sw/linux/rv64/target.sh) 归档目标目录。Bootlin 配置为 LP64D，目标根文件系统不带依赖硬浮点的运行库或 BusyBox。[静态 /init](../../sw/linux/rv64/init.S) 单独以 `-march=rv64imac -mabi=lp64` 生成。它调用 openat、read 和 write 读取并输出 /etc/issue，打印成功标记后等待。当前没有交互式 shell，也未移植 RV32 游戏。

## 验证与性能解读

- `test-rv64` 在 4 GiB 以上放置代码和结果。GCC 15.2 和 LLVM 18 分别生成 RV64IM、RV64IMC 镜像。每种镜像比较 2048 个 64 位结果与 QEMU 签名，覆盖两种发射宽度、四组背压和五个陷入用例。各宽度和背压下的退休数必须相同。
- [系统用例](system.S)检查次槽分支和非法尾指令、冷 AMO、保留失效、PLIC、CLINT、译址权限、跨页取指、MPRV、SUM、MXR、A/D 缺失和精确异常。三次运行分别注入 DECERR、错误 ID 和缺失 RLAST，后两次还延迟响应。最后把只读页改为用户代码，执行一条 ADDI 再 ECALL，要求恰有一个 U 模式提交组。
- [启动测试](../../tb/exn_linux64.cpp)比对缓存返回值与 RAM，要求内核启动 /init、打印 `Exaon Buildroot RV64` 和 `EXAON RV64 USERSPACE PASS`，并确有双发射和用户态退休。QEMU 只参与第一项签名对照。

零等待的 RV64IMC 整数用例从复位运行至 ECALL，GCC 单发射 23,909 周期，双发射 23,270 周期，LLVM 分别为 23,197 和 22,818。这个除法密集用例采用裸核 64 位滑动取指窗口。AXI 顶层仅在 8 字节对齐的窗口起点允许配对。

Docker 启动样本在第 531,169,280 周期检查到成功，退休 55,365,544 条指令，其中 4,395,010 组双发射，U 模式提交 16 组。外部 AXI 读 23,391,462 次、写 6,894,715 次。计数包括固件、内核和等待，检查间隔为 65,536 周期。平均 IPC 约 0.104，随镜像和仿真环境略有变化。后续优先分离取指与数据请求，为顺序取指增加缓冲，同时保留重定向取消、跨页故障和 FENCE.I 测试。RV32 的 CoreMark 和 Embench 结果只用于验证原有路径未回退。

## 面积和时序复测

两边使用同一 [ORFS 镜像](../openroad/measure.sh)、Nangate45 typical、10 ns 时钟、2 ns 输入输出延迟和八个 256×32 FakeRAM。复测使用独立工作树及新的输出目录。RV64 同步高有效复位参与时序分析，RV32 保留原始 rst_n 例外。

```sh
set -e
run="$PWD/build/rv64/ppa-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$run"
git worktree add --detach "$run/snapshot" rv32-v1.0
RTL_DIR="$run/snapshot/rtl" CLOCK_NS=10.0 PPA_DIR="$run/rv32" bash flows/openroad/measure.sh l1-sram
bash flows/openroad/close.sh "$run/rv32"
git worktree remove "$run/snapshot"
CLOCK_NS=10.0 PPA_DIR="$run/rv64" bash flows/openroad/measure.sh rv64
bash flows/openroad/close.sh "$run/rv64"
```

RV32 使用 `exn_axi4_top` 标量配置，包含 CLINT、分支预测和各 4 KiB 的独立 I/D Cache。RV64 测量 `exn_axi64`，不含 SoC 外设，统一 4 KiB 数据和标签各占四个宏。两个设计在功能、存储容量和并发度上都有差别，不能把面积差归因于 XLEN。Yosys 面积只统计标准单元，OpenROAD 面积包含存储宏。估频使用 CTS 修复后的布局寄生参数，未做详细布线或多角签核。

| 修复后 | Yosys 面积 µm² | OpenROAD 面积 µm² | 建立 / 保持裕量 ns | 核内估频 MHz | 含接口估频 MHz |
|---|---:|---:|---:|---:|---:|
| RV32 `e7f21cb` | 282,698 | 334,303 | 4.1982 / 0.0723 | 176.54 | 172.36 |
| RV64 `bb3efc4` | 136,606 | 182,569 | 3.9259 / 0.0505 | 164.63 | 164.63 |

两组建立时间总负裕量均为零。核内估频取自 `report_clock_min_period`。含接口列保持 2 ns 外部延迟不变，按 `1000 / (10 - 最差建立裕量)` 估算。两边实际验证的约束为 100 MHz，没有在估算极限频率重新布局。RV32 最慢路径从 `m_axi_rvalid` 到 `u_core.u_ifetch.ic_base[29]`，RV64 从 `cpu.valid[2]` 到 `cpu.pc[57]`。RV64 面积小 45.4%，含接口估频低 4.5%。后续应先检查提交旁路到 PC 重定向的组合路径，再评估取指缓冲对周期和频率的综合影响。
