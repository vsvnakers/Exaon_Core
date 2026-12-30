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

## P1 至 P4 的实现范围

1. [整数流水线](../../rtl/rv64/exn_pipe64.v)采用 IF、PD、ID、EX、MEM、MR、WB、COMMIT 八级顺序流水线。两条指令配对时，第一条限简单整数运算，第二条可做简单整数运算或条件分支。按实际读写寄存器过滤 RAW 和 WAW，两个槽都可旁路。非法尾指令单独重放，已提交的头指令不会重复执行。ID 锁存四路读数，EX 停顿时接收提交旁路。乘法先锁存操作数，下一拍取积，除法迭代执行。[裸核](../../rtl/rv64/exn_core64.v)保留原端口，默认 `PRIV=0`，遇陷入时停机供差分检查。
2. [AXI4 顶层](../../rtl/rv64/exn_axi64.v)启用特权处理。取指命中可与数据访问并行。两侧的缺失和页表遍历共用一个在途事务，空闲时优先接收数据请求。64 位小端单拍传输，固定 ID 0，AW 和 W 可独立握手。地址从 `0x80000000` 起按可缓存 RAM 处理，低地址数据访问保留原始字节地址和宽度。[独立 I/D 缓存](../../rtl/rv64/exn_l1_64.v)均为物理索引、物理标签、直映，默认各 1024 行 × 8 B。D 侧写穿，普通写缺失不分配，命中和 AMO 在 B 成功后合并字节，错误应答清空 D 侧有效位。支持 W/D 的 LR、SC 和 AMO。原子性限定单 hart 独占 RAM，未实现 AXI 独占事务或外部写入监听。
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
- [BTB](../../rtl/rv64/exn_btb64.v)使用 32 项、局部标签和两位饱和计数器。用发射组首 PC 索引，可预测次槽分支。只记录同一 2 MiB 区域内的目标。EX 复核实际方向和完整目标，错误时重定向，下一拍训练。跨区域跳转仍可执行。
- 裸地址 Load 可用锁存的基址提前探测 D 侧。MEM 校验旁路后的地址、完整物理标签及 RAM 范围。猜错时按正常路径查找，探测本身不会访问总线。普通裸地址写可重叠查标签和 AW/W 握手。页表、MMIO 与原子操作仍按原有权限和顺序规则处理。

## 验证与性能解读

- `test-rv64` 在 4 GiB 以上放置代码和结果。GCC 15.2 和 LLVM 18 分别生成 RV64IM、RV64IMC 镜像。每种镜像比较 2048 个 64 位结果与 QEMU 签名，覆盖两种发射宽度、四组背压和五个陷入用例。各宽度和背压下的退休数必须相同。
- [取指测试](../../tb/exn_fetch64_tb.sv)开关预取各运行 50,000 拍，用独立字节流核对跨拍配对、随机背压、重定向、同拍回填取消和跨页异常。
- [系统用例](system.S)检查热缓存自修改代码、FENCE.I、Load 基址旁路、次槽分支和非法尾指令、冷 AMO、保留失效、PLIC、CLINT、译址权限、跨页取指、MPRV、SUM、MXR、A/D 缺失和精确异常。三次运行分别注入 DECERR、错误 ID 和缺失 RLAST，后两次还延迟响应。最后把只读页改为用户代码，执行一条 ADDI 再 ECALL，要求恰有一个 U 模式提交组。
- [启动测试](../../tb/exn_linux64.cpp)比对缓存返回值与 RAM，要求内核启动 /init、打印 `Exaon Buildroot RV64` 和 `EXAON RV64 USERSPACE PASS`，并确有双发射和用户态退休。QEMU 只参与第一项签名对照。

零等待的 RV64IMC 裸核整数用例从复位到 ECALL，GCC 单发射 24,107 周期，双发射 23,468 周期。LLVM 分别为 23,395 和 23,016。该用例有大量迭代除法，外部直接提供滑动取指窗口。

同一份 OpenSBI、Linux 和 DTB 下，两个 Docker 仿真均进入静态用户程序并打印成功标记。检查间隔为 65,536 周期。启动消耗包含中断、固件、内核和等待，两个版本的动态指令流略有差别。

| 版本 | 到用户态检查点的周期 | 退休指令 | 双发射组 | 用户提交组 | AXI 读 / 写 |
|---|---:|---:|---:|---:|---:|
| RV64 `dcd94a4` | 531,169,280 | 55,365,388 | 4,395,006 | 16 | 23,391,727 / 6,894,725 |
| RV64 分离 L1 | 177,864,704 | 54,814,873 | 9,734,282 | 21 | 12,781,583 / 6,871,627 |

同频到达检查点约快 2.99 倍。[CoreMark、Embench 和物理对比](perf/README.md)记录同镜像退休校验、容量扫描、面积、时序和复现命令。
