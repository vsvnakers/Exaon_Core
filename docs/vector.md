# RV32 整数向量实验

[向量单元](../rtl/vector/exn_vector.v)采用 [RVV 1.0 编码](https://docs.riscv.org/reference/isa/unpriv/v-st-ext.html)，默认关闭。当前以 Zve32x 1.0 为兼容目标，支持 8、16、32 位整数。见[QEMU 与 ACT4 复现流程](../flows/zve/README.md)。保持 `misa.V=0`，设备树不声明 V 或 Zve32x。仅用于受控的裸机程序，Linux 尚无向量上下文切换支持。不要将任意以 Zve32x 为目标的二进制直接部署在此配置上。

[整数推理算子与双路 L3](../flows/int8/README.md)记录当前指令、复现镜像、INT8 点积和物理测量。下方微基准对比向量 P0 与 `c15a484`。末尾保留首版向量核的物理测量。

## 构建与验证

```sh
make docker-int8
make test-vector-unit
make test-vector bench-vector TOOLCHAIN=llvm
# 支持 RVV intrinsics 的 GCC，按本机安装路径设置前缀
make test-vector bench-vector TOOLCHAIN=gcc RV_PREFIX=riscv-none-elf-
verilator --lint-only -Wall -DEXN_VECTOR --top-module exn_axi4_top -f rtl/filelist.f
fusesoc --cores-root . run --target=lint exaon:core:exaon_core --EXN_VECTOR
```

`make test-vector` 包含单元测试、关闭扩展的非法指令测试和开启扩展的整核程序。编译目标 `rv32imac_zicsr_zve32x_zvl128b` 提供汇编器和 C 内建函数，ABI 保持 ILP32。软件先将 `mstatus.VS` 设为非零，再用 `vsetvli` 等指令配置元素宽度和实际长度。

| 测试 | 检查内容 |
|---|---|
| [C++ 标量模型](../tb/exn_vector_tb.cpp) | 5,760 组算术对照，包含目的寄存器别名、掩码、不同 VL 与起始位置。另测访存背压、总线错误、未对齐和掩码访存 |
| [分组与访存](../tb/programs/test_zve32x.S) | 128 元素、vstart=111、标量结果、掩码、压缩、分段、跨步、索引、整组传送和除法边界 |
| [配置和异常](../tb/programs/test_vector.S) | VS 关闭、配置回读、符号比较、尾部保留、零长度、非法配置和不支持的指令 |
| [Sv32 跨页](../tb/programs/test_vector_fault.S) | e32 和 e8 分别在索引 2、8 发生读缺页和写保护。核对故障地址、vstart 和已完成的数据，另测旧标量缺页取消年轻向量操作，以及普通和分段 fault-only-first 加载缩短 vl |
| [向量依赖](../tb/programs/test_vector_chain.S) | 检查标量重叠、提前消费、写后写、掩码和归约初值依赖。仿真要求实际发生旁路并精确计数合并写请求 |
| [C 内建函数](../tb/programs/test_vector_c.c) | GCC 与 LLVM 生成的 79 元素乘加，另测 m8 数据、m2 索引、掩码计数和压缩写回 |
| [关闭扩展](../tb/programs/test_vector_off.S) | 原标量 ISS 与 RTL 核对配置、加载和存储指令的非法指令异常 |

原标量 ISS 不认识向量指令，向量程序用独立模型和程序内校验。默认四组总线随机种子为 0、1、7、42。本次 GCC 15.2 和 LLVM 均通过。关闭扩展后 `make compare` 的 20 项结果与 [hybrid.csv](../flows/compare/hybrid.csv) 完全一致。

## Zve32x 验证结果

| 检查 | 结果 | 范围 |
|---|---:|---|
| ACT4 与 Sail 0.17.1 | 528/528 | 固定版本 RV32 Zve32x 非特权计划，445 个不同指令名。自检 ELF 在整核 RTL 上执行 |
| QEMU 8.2.2 与 RTL | 2861/2861 | 固定种子的整数、掩码、定点、归约和重排结果，包含 vxsat |
| LLVM 和 GCC 15.2 | 均通过 | 裸机汇编、C intrinsics、缺页恢复、向量关闭和 DP4A 独立开关 |

在临时测试副本中将第一条 `vadd.vv` 替换为 `vsub.vv`，同一参考签名触发失败。上述记录仅代表这组配置和测试，尚未取得 RISC-V 官方认证。ACT4 与 QEMU 的复现入口和依赖见[测试说明](../flows/zve/README.md)。

相对向量 P0，256 元素标准 INT8 点积由 1127 降至 1111 周期。按元素写回省掉了每轮宽化写高半组的额外一拍。自定义点积仍为 453 周期。标量 20 个镜像哈希和周期逐项一致。

## Zve32x 的面积和时序

沿用[向量 P0 测量流程](../flows/int8/README.md)，两版都启用向量和自定义点积，I/D 各 4 KiB，关闭 L2 和 Zba/Zbb。使用 Nangate45 典型角与 256×32 FakeRAM。表内为独立 CPU 在 5 ns 目标下修复后的结果，使用时钟树与布局寄生估计，尚未布线或做多角签核。

| 版本 | 含 SRAM 面积 µm² | 建立 / 保持余量 ns | 建立 TNS ns | 估算 MHz |
|---|---:|---:|---:|---:|
| c320b45 向量 P0 | 486,990 | +0.0478 / +0.0861 | 0 | 201.93 |
| 52193f8 Zve32x | 500,746 | −1.1304 / +0.0847 | −15,541.55 | 163.12 |

面积增加 2.82%，估算最高频率下降 19.22%。Zve32x 未达到 200 MHz。最慢路径从 `u_core.u_vector.state[0]` 到 `u_core.u_vector.vr[18][63]`。下一步优先将向量状态译码、操作数选择和寄存器写回分拍，再复测周期与时序。

复核 160 MHz 时，在输出目录复制 `constraint.sdc`，将 `clk_period` 改为 6.25 ns，输入输出延时仍取周期的 20%。使用 `close.tcl` 的初始化段读取 `closed.odb` 和新约束，在 `estimate_parasitics -placement` 后直接报告建立、保持、TNS 和最小时钟周期，不再修复或移动单元。建立 / 保持余量为 +0.1196 / +0.0847 ns，建立 TNS 为零。按 P0 的 200 MHz 和本版的 160 MHz 换算，标准点积约从 5.64 µs 增至 6.94 µs。

另从原始 CTS 数据库以 7.5 ns 重新修复，面积为 499,191 µm²，建立 / 保持余量为 +0.0445 / +0.0847 ns，建立 TNS 为零。该布局只用于检查宽松约束下的修复结果。

## 执行与边界

- 32 个 128 位向量寄存器。e8 支持 mf4 到 m8，e16 支持 mf2 到 m8，e32 支持 m1 到 m8。VL 最大为 128，vstart 可表示索引 0 到 127。按各操作数的有效宽度检查寄存器组对齐、越界和重叠。非活动元素和尾部保留原值。
- 支持 `vsetvl`、`vsetvli`、`vsetivli` 和向量 CSR。无法支持的配置置 vill 并清零 VL。标量结果经 MEM 转发，包括 `vmv.x.s`、`vcpop.m` 和 `vfirst.m`。
- 新增高半乘法、除法和余数、进位和借位、宽化加减、饱和与平均运算、掩码逻辑、前缀、索引生成、滑动、收集、压缩与整组移动。单寄存器常用同宽操作保留四通道路径。跨组及复杂操作按元素顺序执行，除法使用独立的迭代式 `exn_div` 实例。自定义 DP4A 保持独立开关。
- 访存支持单位步长、跨步、有序和无序索引、分段、掩码、整寄存器以及 fault-only-first 加载。地址要求按元素自然对齐。索引操作使用无符号字节偏移，非有序操作也按顺序完成。分段异常从故障段重启，可能重做段内已完成的字段。fault-only-first 在元素 0 出错时陷入，后续元素出错则缩短 VL。沿用标量 MMU、L1D、指令缓存失效和 LR/SC 预留清除机制。

## 向量 P0 的时序与依赖

向量指令只从第一槽发射。旧 MEM 访存确认成功后，EX 才允许向量指令修改状态。`vset*` 返回的 VL 通过标量记分牌在 MEM 转发。CSR、FENCE、异常和中断都等待未完成的向量写回。

1. **标量重叠**。单寄存器同宽 ALU、比较、乘加和可选点积锁存源操作数、掩码和旧目的值。单项记分牌跟踪目的寄存器和已完成前缀。启动后 EX 可继续处理标量指令。第二条 ALU、向量加载、配置和混合宽度运算仍需等待。
2. **分组旁路**。例如 e8、VL=16 的 `vadd.vi v3,v1,2` 后接 `vse8.v v3,(a1)`，首组结果可在最后一组写回前送往 LSU。归约也可提前读取 vs2。比较结果、未就绪的掩码、归约初值或目的写冲突会阻塞发射。当前没有通用 ALU 到 ALU 的链式执行。
3. **访存合并**。在物理地址 `0x80000000–0x8fffffff` 的 RAM 窗口内，地址与元素组均对齐、组内全部有效时，每个 32 位请求传送 4 个 e8 或 2 个 e16。集成时须保证此窗口为普通内存。其他地址、零散掩码和不完整尾组沿用逐元素访问，关闭的元素不发请求。最多一个在途请求。合并字不会跨页，响应出错时从该字首个元素重启。

## 同一镜像下的周期

`make bench-vector TOOLCHAIN=llvm` 运行两个程序。I/D 各 4 KiB，关闭 L2，预热后用 `rdcycle` 包围函数调用，逐元素校验。种子为 0、1、7、42。旧版使用相同的测试源码和 `c15a484` RTL，分别核对过两组二进制 SHA-256。

| 内核 | 旧版平均周期 | P0 四次周期 | P0 平均周期 | 同频加速 |
|---|---:|---|---:|---:|
| [128 项 INT32 乘加](../tb/programs/bench_vector.S)，标量展开 | 709 | 708、714、709、710 | 710.25 | 1.00× |
| 同上，向量 | 2363 | 1028、1029、1030、1029 | 1029 | 2.30× |
| [256 字节逐项加一](../tb/programs/bench_vector_bytes.S)，向量 | 1521.5 | 377、379、380、379 | 378.75 | 4.02× |

字节程序每轮读取 16 字节、加一再写回。临时将 `pack_ok` 固定为 0，平均为 956.75 周期。单独让所有向量消费者等待 `busy` 清零，平均为 427.25 周期。两个实验分别从 P0 修改，收益不可相加。另用 LLVM 运行种子 0 到 99，整核依赖测试每个种子均观察到 5 次提前接受存储、6 拍提前归约和 20 个合并存储请求。

INT32 乘加每个元素已经占满一个字，合并不适用。加载、存储和乘加仍分别占用 EX 640、192、64 拍，向量总周期比标量多约 45%。下一步可评估多个在途读请求及加载结果旁路，同时保留跨页恢复测试。

## 首版 e057a21 面积与时序

同一份 RTL 分别关闭和开启 `EXN_VECTOR`，使用 [OpenROAD 流程](../flows/openroad/README.md)、Nangate45 典型角与 256×32 FakeRAM。独立 CPU 的 I/D 各 4 KiB，开启取指突发，关闭 L2、Zba/Zbb。面积含 SRAM。

| 配置 | 5 ns 修复前建立余量 | 修复后面积 µm² | 修复后建立 / 保持余量 ns | 估算 MHz |
|---|---:|---:|---:|---:|
| 标量 | −0.1506 ns | 334,346 | +0.1268 / +0.0839 | 205.21 |
| 向量 | −2.1664 ns | 430,774 | +0.0546 / +0.0875 | 202.21 |

两版修复后建立时间总负余量均为零，均通过 200 MHz 目标。向量版面积增加 28.84%，估算频率下降 1.46%。修复后向量版最慢路径从 L1D 的 `bank.select[0]` 到前端 `spill_fault[2]`，后续应检查共享访存控制对前端的影响。频率基于时钟树和布局寄生估计，尚未完成布线和多角签核。

```sh
set -e
for vector in 0 1; do
    dir="$PWD/build/vector/run-$vector"
    VECTOR=$vector L1_BITS=7 PPA_DIR="$dir" bash flows/openroad/measure.sh l1-sram
    bash flows/openroad/close.sh "$dir"
done
```

重复测量时选择新目录，避免误用旧检查点。
