# RV64 开发与验证

`dev` 以 RV64 为主。默认纯 Verilog 配置使用 RV64IMAC、Zicsr、Zifencei、Zicntr、Zba、Zbb、Zbs 和 Sv39。定义 `EXN_RV64_NO_B` 可去掉三组位操作。可选 SystemVerilog 配置增加 F、D、Zcd。两种配置都能运行 OpenSBI 和 Linux 6.6，分别验证静态 LP64 和 LP64D 用户程序。RV32 只做兼容维护。历史版本见 [rv32-v1.0](../../docs/versions.md)。

本文介绍 P4 系统核。[Exaon Quasar](../x1/README.md) 的第一代实现 X1 是实验性的四至八宽乱序核，复用 P4 的整数执行单元和可选 CVFPU。Quasar 也可以通过 `EXN_X1_SYSTEM` 复用这里的特权模块、SoC 和镜像，入口见[系统接口与复现](../x1/README.md#系统接口与复现)。下面的 Linux、PMP、Sv39 和浮点结果只适用于 P4。

## 从仓库根目录复现

```sh
make docker-rv64          # 整数差分、取指队列和特权系统用例
make compare-deps         # 初始化 CVA6、CVFPU 和对比子模块
make docker-rv64-gc       # LLVM 硬浮点 ABI 检查
make compare-rv64         # 可选，另需宿主机 Verilator、GCC 和对比子模块
make linux64-image        # OpenSBI、内置 Buildroot initramfs 的 Image、DTB
make docker-test-linux64  # 在 Verilator 上运行 RV64 SoC
make linux64-image RV64_GC=1
make docker-test-linux64 RV64_GC=1
```

容器回归需要 Bash、Make、curl、shasum 和 Docker。[性能对比](perf/README.md)单独使用宿主机工具。首次构建需要联网。[源文件清单](../../sw/linux/rv64/sources.txt)固定六项下载的 SHA256。Linux 包与 RV32 共用 `build/os/linux.tar.xz`，其余输入和镜像位于 `build/rv64/os/`。Dockerfile 固定 Ubuntu 24.04 基础镜像，APT 软件包随软件源更新。固件和内核使用宿主架构的 Linux 容器，Buildroot 的 Bootlin 工具需要 linux/amd64，Apple Silicon 上要启用 amd64 模拟。工具镜像和下载就绪后，构建容器及仿真容器均关闭网络。

已有镜像时，`RV64_ROOT_IMAGE=exaon64-rootfs:dev RV64_BUILD_IMAGE=exaon64-firmware:dev make linux64-image` 跳过工具镜像构建。宿主机有 Verilator 时可用 `make test-linux64`，指定 `RV64_IMAGES` 可选择其他镜像目录。已有交叉工具链、Icarus Verilog 和 qemu-riscv64 时也可以直接运行快速测试。

```sh
make test-rv64-main TOOLCHAIN=gcc RV_PREFIX=riscv-none-elf-
make test-rv64-main TOOLCHAIN=llvm LLVM_BIN=/usr/lib/llvm-18/bin
verilator --lint-only -Wall --top-module exn_soc64 -f rtl/rv64/filelist.f -f rtl/rv64/soc.f
iverilog -g2005 -tnull -s exn_soc64 -f rtl/rv64/filelist.f -f rtl/rv64/soc.f
make check-banks
```

默认 `make` 运行 `test-rv64-main`，包含整数差分、特权系统和存储层级。如果 PATH 中没有 `qemu-riscv64` 且未指定 `QEMU64`，则自动调用 `make docker-rv64`。原有 `make test` 继续运行 RV32 兼容回归。使用 xPack GCC 时将 `riscv-none-elf-*` 放进 PATH。

## 浮点、位操作和架构测试

- [两个整数槽](../../rtl/rv64/exn_zb64.v)都支持 [Zba、Zbb、Zbs](https://docs.riscv.org/reference/isa/unpriv/b-st-ext.html)。`misa.B` 与编译配置同步。
- 浮点仿真按 `-f rtl/rv64/fd.f -f rtl/rv64/filelist.f` 的顺序读入。前者定义 `EXN_RV64_FD`，使用 CVA6 子模块固定的 [CVFPU](https://github.com/openhwgroup/cvfpu/tree/355c388ed0899643d41194aed22d3bd2c09e84b3) 和 C910 除法、平方根单元。[浮点接口](../../rtl/rv64/exn_fp64.sv)有 32 个 64 位寄存器，支持 NaN boxing、动态舍入、累积异常标志和 FCSR。EX 等待单个运算完成，浮点访存复用现有 LSU。FS 关闭时触发非法指令，写入浮点状态时置 Dirty。该配置支持 [F](https://docs.riscv.org/reference/isa/unpriv/f-st-ext.html) 和 [D](https://docs.riscv.org/reference/isa/unpriv/d-st-ext.html) 的标量路径，未接入 RVV。
- `make test-rv64-gc` 用汇编调用按 `-march=rv64gc_zba_zbb_zbs -mabi=lp64d` 编译的 C 函数，检查 fa0/fa1 传参、栈上浮点访存、FS 陷入、除零标志和 SD。支持 GCC 和 Clang。
- [ACT 适配器](act.py)从上游 RVA20S64 模板派生本核配置，使用 16 项 PMP、4 KiB 粒度、Sv39、对齐异常和 B 扩展。用 [ACT4 固定提交](https://github.com/riscv/riscv-arch-test/tree/5cea4c08876c1844c827a878987c8d2f8b8cd305)、Sail 0.17.1、uv 和 xPack GCC 15.2。使用上游自检程序，监测 tohost。测试选择和仿真 RAM 只覆盖这里声明的范围，不代表正式认证。

```sh
make compare-deps
rev=5cea4c08876c1844c827a878987c8d2f8b8cd305
act=build/zve/riscv-arch-test-act4
mkdir -p "$act"
curl -fLsS "https://codeload.github.com/riscv/riscv-arch-test/tar.gz/$rev" -o build/zve/act.tar.gz
tar xzf build/zve/act.tar.gz -C "$act" --strip-components=1
# 将 sail_riscv_sim 和 riscv-none-elf-* 放入 PATH
make test-rv64-act TOOLCHAIN=gcc RV_PREFIX=riscv-none-elf-
make test-rv64-act ACT_ARGS=--replay
make test-rv64-act ACT_ARGS=--replay RV64_BYPASS=1
make test-rv64-act ACT_ARGS=--replay RV64_CLUSTER=1
make test-rv64-act ACT_ARGS=--replay RV64_CLUSTER=1 RV64_BYPASS=1
```

基础硬浮点、同拍 Load 旁路、外层缓存及两项同时开启四种配置各通过 506/506。包括 F 84 项、D 116 项、Zcd 4 项、位操作 40 项、PMP 74 项、虚存 56 项，其余覆盖整数、压缩、原子和 CSR 等。退休计数在读取前先排空旧指令。改变测试集、工具版本或配置后重新生成 ELF。

## 当前实现范围

1. [整数流水线](../../rtl/rv64/exn_pipe64.v)采用 IF、PD、ID、EX、MEM、MR、WB、COMMIT 八级顺序流水线。两条指令配对时，第一条可做简单整数运算或普通 Load/Store，第二条可做简单整数运算或条件分支。按实际读写寄存器过滤 RAW 和 WAW，两个槽都可旁路。非法尾指令单独重放，已提交的头指令不会重复执行。ID 锁存四路读数，EX 停顿时接收提交旁路。乘法先锁存操作数，下一拍取积，除法迭代执行。[裸核](../../rtl/rv64/exn_core64.v)保留原端口，默认 `PRIV=0`，遇陷入时停机供差分检查。
2. [AXI4 顶层](../../rtl/rv64/exn_axi64.v)启用特权处理。取指命中可与数据访问并行。两侧的缺失和页表遍历共用一个在途事务，空闲时优先接收数据请求。64 位小端，固定 ID 0，AW 和 W 可独立握手。物理地址从 `0x80000000` 起按可缓存 RAM 处理，低地址数据访问保留字节地址和宽度。**外部 RAM 从设备需支持八拍 WRAP 读**。ROM、页表遍历、原子操作、MMIO 和所有写仍为单拍。支持 W/D 的 LR、SC 和 AMO。原子性限定单 hart 独占 RAM，未实现 AXI 独占事务或外部写入监听。
3. [特权逻辑](../../rtl/rv64/exn_priv64.v)实现启动所用的 M/S/U CSR、异常和中断委托、返回指令及周期和退休计数。Sv39 硬件遍历支持 4 KiB、2 MiB、1 GiB 叶子，16 项直映 TLB 按 4 KiB 子页缓存。SATP 写入和 SFENCE.VMA 全量失效。缺 A 位或写缺 D 位时报告页故障。[PMP](../../rtl/rv64/exn_pmp64.v) 采用 16 项、56 位物理地址、4 KiB 粒度，支持 TOR、NAPOT 和锁定。按[特权规范](https://docs.riscv.org/reference/isa/priv/machine.html)在有效权限下检查取指、数据和页表读取。S/U 无匹配时拒绝访问，M 模式固件进入低权限前需配置 PMP。保护配置变化会清除地址翻译和取指页授权。独立裸核接口没有完整的物理总线检查，保护测试使用 AXI 顶层。
4. [SoC](../../rtl/rv64/exn_soc64.v)接入 64 位 CLINT、单源双上下文 PLIC 和 16550 兼容 UART。仿真器只提供外部启动 ROM、128 MiB RAM、AXI 应答和串口观察。UART 为字节流接口。仿真配置的 MTIME 每 250 周期加一，上板时需按实际时钟调整分频和[设备树](../../sw/dts/exaon64.dts)。

| 地址 | 用途 |
|---|---|
| `0x1000` | ROM 设置 hart 0 和 DTB 指针，跳至固件 |
| `0x02000000`、`0x0c000000`、`0x10000000` | CLINT、PLIC、UART |
| `0x80000000` | OpenSBI 1.5.1 fw_jump.bin |
| `0x80200000` | Linux 6.6 Image |
| `0x87000000` | board.dtb |

Buildroot 2025.02.1 执行 `target-finalize`，由 [target.sh](../../sw/linux/rv64/target.sh) 归档。默认 [静态 /init](../../sw/linux/rv64/init.S) 使用 LP64，读取 /etc/issue 并写到控制台。使用 `RV64_GC=1` 时启用内核 FPU、[独立设备树](../../sw/dts/exaon64-gc.dts) 和 LP64D 程序。程序在用户态调用 [C 函数](../../sw/linux/rv64/polynomial.c)，经历 openat、read 和 write 后验证双精度结果仍为 16，并打印 `EXAON LP64D PASS`。两套输出分别放在 `build/rv64/os` 和 `build/rv64/os-gc`。目前没有交互式 shell 或 RV64 图形栈。

## 预测、预取和恢复

- [取指队列](../../rtl/rv64/exn_fetch64.v)保存三个对齐的 64 位数据拍及各自的异常类型。消费 PC 可按 2 到 8 字节推进，跨拍配对要求第二拍有效且无异常。首指令在页尾仅需 16 位时不会提前报告下一页故障。跨页的 32 位指令在第二页故障时将 EPC 指向起始地址，TVAL 指向第二半字。
- 页内预取复用经过授权的 VPN、PPN 和特权级。换页时重新请求翻译，SATP 写入和 SFENCE.VMA 清除授权。重定向丢弃队列，已发出的 AXI 事务仍需握手结束。与重定向同拍完成的物理回填可保留，但不能更新取指权限。FENCE.I 优先清除全部 I 侧有效位。
- [取指目标队列](../../rtl/rv64/exn_ftq64.v)按发射组保存预测方向、目标低位、PC 索引、历史快照、预测来源和备选方向。16 项覆盖正常流水线以及等待写应答的组。取指、EX 和退休各有指针。预测错误只清除年轻组，异常同时撤销故障组。MEM 和写缓冲各保留恢复位置，配对分支遇到更早的访存故障时能回滚历史。
- [预测器](../../rtl/rv64/exn_btb64.v)用组首 PC 访问 128 项 BTB，可预测次槽分支。方向使用两位基础计数器和两张各 32 项的 TAGE 表。历史长度为 4、16，各项有 8 位标签、三位饱和计数器和一位有用标记。最长匹配优先，方向错误时尝试分配更长历史。EX 比较完整目标，退休后才更新表。8 项返回栈按 x1/x5 提示在 EX 处理压栈、出栈和协程切换。局部目标限制在同一 2 MiB 区域，跨区域跳转由 EX 纠正。预测队列只提前保留下一组，尚无多块超前预测或独立的间接跳转预测表。

## 访存、回填和异常

- [I/D 各 16 KiB](../../rtl/rv64/exn_l1_64.v)，每侧 128 组 × 2 路 × 64 B，物理索引和标签，每组一位 LRU。每侧用四个 1024×32 数据数组和四个 128×32 标签数组。改变 `L1_BITS` 可选 4、8、16、32 KiB，行宽固定。基础 L1 每次只接受一条新缺失，读突发必须排空。
- RAM 读缺失从目标 8 B 拍启动，`ARLEN=7`、`ARSIZE=3`、`ARBURST=2`。首拍成功即可重新开始消费，顺序取指可直接接收匹配的后续拍。替换时先撤销旧行的有效位，八拍全部正确才发布整行。首拍错误随请求报告，后续拍出错只放弃该行，下一次访问重取。重定向后仍排空已发出的突发，FENCE.I 优先于回填。
- EX 用旁路后的基址探测 D 侧，MEM 核对完整地址、标签和权限。裸地址命中可直接写 MR。紧邻的真实依赖等待一拍再从 MR 旁路，避免把 SRAM、对齐器和 EX 运算串联。翻译请求需先完成权限检查。
- Load 后紧邻的 Store 可直接接收数据。可选 `LOAD_BYPASS=1` 将 Load 命中送入同拍 EX，也会延长 SRAM 到执行单元的组合路径。
- D 侧写穿，普通写缺失与冷原子读不分配。[四项写缓冲](../../rtl/rv64/exn_store64.v)只接收不需要额外保护检查的 M 模式普通 RAM 写。对外一次发送队首一笔，独立保持 AW/W。待确认的写按字节从新到旧确定 Load 数据，覆盖不全时等待。条件分支能提前执行，退休训练仍受 B 约束。WB 被占用时只接收额外的、未配对的普通写。失败时清空 D 侧有效位，按最老写的 PC 和地址报告异常，撤销尾指令和年轻组。MMIO、译址写和原子操作保持串行。

## 可选 L2 和共享 L3

在 `filelist.f` 后追加 [cluster.f](../../rtl/rv64/cluster.f)，顶层选择 [exn_cluster64](../../rtl/rv64/exn_cluster64.sv)。这是带 AXI 主口的 CPU 包装器。默认 `exn_soc64` 仍直连原有接口。L2 和 L3 均直映，分别设 `L2_BITS=12` 和 `L3_BITS=15`，每行 64 B。复位释放后用 32,768 拍并行清空两级有效位 RAM，此期间阻塞请求。容量按 `64 × 2^BITS` 字节计算，L3 索引宽度不小于 L2。

- CPU 与只读设备共用[四项缺失表](../../rtl/rv64/exn_outer64.sv)。相同行合并，其他行可命中返回。对外按固定 ID 顺序发出八拍 INCR 读，允许四条行请求在途。CPU 侧还原首字优先的 WRAP 顺序。CPU 本身仍只等待一笔需求读。可选 `NEXT_LINE` 预取不跨 4 KiB 页。填充错误不会发布标签。
- 设备提交物理行地址 `dev_line[63:6]`，配合 `dev_valid/dev_ready` 握手。最多四条设备请求，响应通过 `dev_rsp/dev_take` 按序交付 512 位数据与 `dev_error`。设备绕开私有 L2，低于 RAM 基址的请求报错。接入方需要限制设备的可访问物理范围，当前没有 IOMMU 或设备写入一致性协议。
- CPU 写入与填充串行，AW 握手使两级相应索引失效。共享数据发布前软件应等待写入完成。未来接入外部写主机还需要处理私有 L1 副本与 LR/SC 保留。
- `make test-rv64-cache` 验证合并、四条在途、顺序响应、命中越过缺失、失效与错误重试。随机测试让 CPU 和设备各请求 4096 行，检查 AXI 背压和交付顺序。`make bench-rv64-cache` 测量 8、128、512 KiB 工作集。`make check-banks` 检查数据、标签与有效位 RAM 的同步读写形状。

## 验证与性能解读

- `test-rv64` 在 4 GiB 以上放置代码和结果。GCC 15.2 和 LLVM 18 分别生成 RV64IM、RV64IMC 镜像。每种镜像比较 2048 个 64 位结果与 QEMU 签名，覆盖两种发射宽度、四组背压和五个陷入用例。各宽度和背压下的退休数必须相同。
- [缓存测试](../../tb/exn_l1_64_tb.sv)覆盖四种容量、同组高位地址冲突、LRU 和中断回填。
- [预测器测试](../../tb/exn_ftq64_tb.sv)检查指针回绕、停顿期间预测稳定、错误回滚、退休训练、返回栈和两档历史选择。
- [取指测试](../../tb/exn_fetch64_tb.sv)开关预取各运行 50,000 拍，用独立字节流核对跨拍配对、随机背压、重定向、同拍回填取消、WRAP 尾拍旁路和跨页异常。
- [系统用例](system.S)检查热缓存自修改代码、FENCE.I、Load 基址旁路、次槽分支和非法尾指令、冷 AMO、保留失效、PLIC、CLINT、译址权限、跨页取指、MPRV、SUM、MXR、A/D 缺失和精确异常。三次运行分别注入 DECERR、错误 ID 和提前或缺失的 RLAST，同时破坏一次 WRAP 第二拍并要求重取。最长写应答延迟 48 周期，覆盖写后除法和错误应答时的整组撤销。最后把只读页改为用户代码，执行一条 ADDI 再 ECALL，要求恰有一个 U 模式提交组。
- [启动测试](../../tb/exn_linux64.cpp)比对缓存返回值与 RAM，要求内核启动 /init、打印 `Exaon Buildroot RV64` 和 `EXAON RV64 USERSPACE PASS`，并确有双发射和用户态退休。[PMP 边界测试](../../tb/exn_pmp64_tb.sv)在有 Yosys 时同时运行综合网表。

零等待的 RV64IMC 裸核整数用例从复位到 ECALL，GCC 单发射 24,110 周期，双发射 22,127 周期。LLVM 分别为 23,398 和 22,050。该用例有大量迭代除法，外部直接提供滑动取指窗口。

下表记录 RTL 仿真到用户态检查点的周期，检查间隔为 65,536 周期。启动过程包含中断、固件、内核和等待。LP64D 镜像包含不同的内核配置和用户程序，不用它做同镜像 IPC 对比。

| 版本 | 周期 | 退休指令 | 双发射组 | 用户提交组 | AXI 读 / 写 |
|---|---:|---:|---:|---:|---:|
| P2 LP64 | 138,805,248 | 54,735,676 | 13,193,474 | 19 | 5,239,770 / 6,876,050 |
| P4 LP64 | 133,365,760 | 54,734,787 | 13,340,657 | 19 | 3,867,466 / 6,874,911 |
| P4 LP64D | 132,317,184 | 54,771,547 | 13,376,245 | 39 | 3,876,795 / 6,875,989 |
| P4 LP64 同拍旁路 | 131,399,680 | 54,765,322 | 13,332,334 | 19 | 3,772,690 / 6,875,448 |
| P4 LP64D 同拍旁路 | 130,285,568 | 54,798,373 | 13,375,601 | 39 | 3,848,414 / 6,875,239 |

默认 LP64 进入用户态比 P2 少 3.92% 周期。用 `make test-linux64 RV64_BYPASS=1` 和 `make test-linux64 RV64_BYPASS=1 RV64_GC=1` 在同一批镜像上复测。开启旁路后两套镜像都通过，分别比各自的默认配置少用 1.47% 和 1.54% 周期。AXI 读取数统计地址事务，P2 的 WRAP 含四拍，P4 含八拍。读取次数减少不等于传输字节数减少。[CoreMark、Embench 和物理对比](perf/README.md)记录同镜像校验、容量扫描、面积和时序。
