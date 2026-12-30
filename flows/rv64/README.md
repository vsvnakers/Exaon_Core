# RV64IMAC 与 Sv39

`dev` 上的 RV64 单核系统可以运行 OpenSBI、Linux 6.6 和一个静态 LP64 用户程序。RV32 默认构建、SoC、FPGA、向量和图形路径保持独立。历史版本见 [rv32-v1.0](../../docs/versions.md)。

## 从仓库根目录复现

```sh
make docker-rv64          # 整数差分、取指队列和特权系统用例
make compare-rv64         # 可选，另需宿主机 Verilator、GCC 和对比子模块
make linux64-image        # OpenSBI、内置 Buildroot initramfs 的 Image、DTB
make docker-test-linux64  # 在 Verilator 上运行 RV64 SoC
```

容器回归需要 Bash、Make、curl、shasum 和 Docker。[性能对比](perf/README.md)单独使用宿主机工具。首次构建需要联网。[源文件清单](../../sw/linux/rv64/sources.txt)固定六项下载的 SHA256。Linux 包与 RV32 共用 `build/os/linux.tar.xz`，其余输入和镜像位于 `build/rv64/os/`。Dockerfile 固定 Ubuntu 24.04 基础镜像，APT 软件包随软件源更新。固件和内核使用宿主架构的 Linux 容器，Buildroot 的 Bootlin 工具需要 linux/amd64，Apple Silicon 上要启用 amd64 模拟。工具镜像和下载就绪后，构建容器及仿真容器均关闭网络。

已有镜像时，`RV64_ROOT_IMAGE=exaon64-rootfs:dev RV64_BUILD_IMAGE=exaon64-firmware:dev make linux64-image` 跳过工具镜像构建。宿主机有 Verilator 时可用 `make test-linux64`，指定 `RV64_IMAGES` 可选择其他镜像目录。已有交叉工具链、Icarus Verilog 和 qemu-riscv64 时也可以直接运行快速测试。

```sh
make test-rv64 test-rv64-system TOOLCHAIN=gcc RV_PREFIX=riscv-none-elf-
make test-rv64 test-rv64-system TOOLCHAIN=llvm LLVM_BIN=/usr/lib/llvm-18/bin
verilator --lint-only -Wall --top-module exn_soc64 -f rtl/rv64/filelist.f -f rtl/rv64/soc.f
iverilog -g2005 -tnull -s exn_soc64 -f rtl/rv64/filelist.f -f rtl/rv64/soc.f
make check-banks
```

## 当前实现范围

1. [整数流水线](../../rtl/rv64/exn_pipe64.v)采用 IF、PD、ID、EX、MEM、MR、WB、COMMIT 八级顺序流水线。两条指令配对时，第一条可做简单整数运算或普通 Load/Store，第二条可做简单整数运算或条件分支。按实际读写寄存器过滤 RAW 和 WAW，两个槽都可旁路。非法尾指令单独重放，已提交的头指令不会重复执行。ID 锁存四路读数，EX 停顿时接收提交旁路。乘法先锁存操作数，下一拍取积，除法迭代执行。[裸核](../../rtl/rv64/exn_core64.v)保留原端口，默认 `PRIV=0`，遇陷入时停机供差分检查。
2. [AXI4 顶层](../../rtl/rv64/exn_axi64.v)启用特权处理。取指命中可与数据访问并行。两侧的缺失和页表遍历共用一个在途事务，空闲时优先接收数据请求。64 位小端，固定 ID 0，AW 和 W 可独立握手。物理地址从 `0x80000000` 起按可缓存 RAM 处理，低地址数据访问保留字节地址和宽度。**外部 RAM 从设备需支持四拍 WRAP 读**。ROM、页表遍历、原子操作、MMIO 和所有写仍为单拍。支持 W/D 的 LR、SC 和 AMO。原子性限定单 hart 独占 RAM，未实现 AXI 独占事务或外部写入监听。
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

## 预测、预取和恢复

- [取指队列](../../rtl/rv64/exn_fetch64.v)保存三个对齐的 64 位数据拍及各自的异常类型。消费 PC 可按 2 到 8 字节推进，跨拍配对要求第二拍有效且无异常。首指令在页尾仅需 16 位时不会提前报告下一页故障。跨页的 32 位指令在第二页故障时将 EPC 指向起始地址，TVAL 指向第二半字。
- 页内预取复用经过授权的 VPN、PPN 和特权级。换页时重新请求翻译，SATP 写入和 SFENCE.VMA 清除授权。重定向丢弃队列，已发出的 AXI 事务仍需握手结束。与重定向同拍完成的物理回填可保留，但不能更新取指权限。FENCE.I 优先清除全部 I 侧有效位。
- [取指目标队列](../../rtl/rv64/exn_ftq64.v)按发射组保存预测方向、目标低位、PC 索引、历史快照、预测来源和备选方向。8 项容纳最多 7 个已接收组和 1 个等待中的预测。取指、EX 和退休各有指针。预测错误只清除年轻组，异常同时撤销故障组。MEM 和写缓冲各保留恢复位置，配对分支遇到更早的访存故障时能回滚历史。
- [预测器](../../rtl/rv64/exn_btb64.v)用组首 PC 访问 128 项 BTB，可预测次槽分支。方向使用两位基础计数器和两张各 32 项的 TAGE 表。历史长度为 4、16，各项有 8 位标签、三位饱和计数器和一位有用标记。最长匹配优先，方向错误时尝试分配更长历史。EX 比较完整目标，退休后才更新表。8 项返回栈按 x1/x5 提示在 EX 处理压栈、出栈和协程切换。局部目标限制在同一 2 MiB 区域，跨区域跳转由 EX 纠正。预测队列只提前保留下一组，尚无多块超前预测或独立的间接跳转预测表。

## 访存、回填和异常

- [I/D 各 8 KiB](../../rtl/rv64/exn_l1_64.v)，每侧 128 组 × 2 路 × 32 B，物理索引和标签，每组一位 LRU。每侧用四个 512×32 数据数组和四个 128×32 标签数组。改变 `L1_BITS` 可选 4、8、16 KiB，行宽固定。两侧缺失和页表遍历共用总线，未实现多笔并发缺失。
- RAM 读缺失从目标 8 B 拍启动，`ARLEN=3`、`ARSIZE=3`、`ARBURST=2`。首拍成功即可重新开始消费，顺序取指可直接接收匹配的后续拍。替换时先撤销旧行的有效位，四拍全部正确才发布整行。首拍错误随请求报告，后续拍出错只放弃该行，下一次访问重取。重定向后仍排空已发出的突发，FENCE.I 优先于回填。
- EX 用旁路后的基址探测 D 侧，MEM 核对完整地址、标签和权限。裸地址命中可直接写 MR。紧邻的真实依赖等待一拍再从 MR 旁路，避免把 SRAM、对齐器和 EX 运算串联。翻译请求需先完成权限检查。
- D 侧写穿，普通写缺失与冷原子读不分配。单项写缓冲仅接收普通裸地址 RAM 写，独立记录 AW/W 握手。B 返回前允许无副作用的年轻运算推进，后续访存按序阻塞，除法、跳转和可能陷入的指令等待。成功后在命中行合并字节。错误时清空 D 侧有效位，用保存的 PC 和地址报告写访问异常，撤销同组尾指令及年轻组。MMIO、译址写及原子操作仍串行完成。

## 验证与性能解读

- `test-rv64` 在 4 GiB 以上放置代码和结果。GCC 15.2 和 LLVM 18 分别生成 RV64IM、RV64IMC 镜像。每种镜像比较 2048 个 64 位结果与 QEMU 签名，覆盖两种发射宽度、四组背压和五个陷入用例。各宽度和背压下的退休数必须相同。
- [缓存测试](../../tb/exn_l1_64_tb.sv)覆盖三种容量、同组高位地址冲突、LRU 和中断回填。
- [预测器测试](../../tb/exn_ftq64_tb.sv)检查指针回绕、停顿期间预测稳定、错误回滚、退休训练、返回栈和两档历史选择。
- [取指测试](../../tb/exn_fetch64_tb.sv)开关预取各运行 50,000 拍，用独立字节流核对跨拍配对、随机背压、重定向、同拍回填取消、WRAP 尾拍旁路和跨页异常。
- [系统用例](system.S)检查热缓存自修改代码、FENCE.I、Load 基址旁路、次槽分支和非法尾指令、冷 AMO、保留失效、PLIC、CLINT、译址权限、跨页取指、MPRV、SUM、MXR、A/D 缺失和精确异常。三次运行分别注入 DECERR、错误 ID 和提前或缺失的 RLAST，同时破坏一次 WRAP 第二拍并要求重取。最长写应答延迟 48 周期，覆盖写后除法和错误应答时的整组撤销。最后把只读页改为用户代码，执行一条 ADDI 再 ECALL，要求恰有一个 U 模式提交组。
- [启动测试](../../tb/exn_linux64.cpp)比对缓存返回值与 RAM，要求内核启动 /init、打印 `Exaon Buildroot RV64` 和 `EXAON RV64 USERSPACE PASS`，并确有双发射和用户态退休。QEMU 只参与第一项签名对照。

零等待的 RV64IMC 裸核整数用例从复位到 ECALL，GCC 单发射 24,110 周期，双发射 22,127 周期。LLVM 分别为 23,398 和 22,050。该用例有大量迭代除法，外部直接提供滑动取指窗口。

同一份 OpenSBI、Linux 和 DTB 下，各版 Docker 仿真均进入静态用户程序并打印成功标记。检查间隔为 65,536 周期。启动消耗包含中断、固件、内核和等待，各版的动态指令流略有差别。

| 版本 | 到用户态检查点的周期 | 退休指令 | 双发射组 | 用户提交组 | AXI 读 / 写 |
|---|---:|---:|---:|---:|---:|
| RV64 `dcd94a4` | 531,169,280 | 55,365,388 | 4,395,006 | 16 | 23,391,727 / 6,894,725 |
| RV64 `41b3cdc` | 177,864,704 | 54,814,873 | 9,734,282 | 21 | 12,781,583 / 6,871,627 |
| RV64 两路 L1 与 FTQ | 138,805,248 | 54,735,676 | 13,193,474 | 19 | 5,239,770 / 6,876,050 |

相对 `41b3cdc`，同频到达检查点所需周期减少 22.0%，加速约 1.28 倍。AXI 读取数统计地址事务，一次 WRAP 包含四个数据拍。[CoreMark、Embench 和物理对比](perf/README.md)记录同镜像退休校验、容量扫描、面积、时序和复现命令。
