# RV32 整数向量实验

[向量单元](../rtl/vector/exn_vector.v)采用 [RVV 1.0 编码](https://docs.riscv.org/reference/isa/unpriv/v-st-ext.html)，默认关闭。它只实现 Zve32x 的一部分。保持 `misa.V=0`，设备树不声明 V 或 Zve32x。仅用于受控的裸机程序，Linux 尚无向量上下文切换支持。不要将任意以 Zve32x 为目标的二进制直接部署在此配置上。

[整数推理算子与双路 L3](../flows/int8/README.md)记录当前指令、复现镜像、INT8 点积和物理测量。下方 32 位乘加与面积表保留首版 `e057a21` 的数据。

## 构建与验证

```sh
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
| [配置和异常](../tb/programs/test_vector.S) | VS 关闭、配置回读、符号比较、尾部保留、零长度、非法配置和不支持的指令 |
| [Sv32 跨页](../tb/programs/test_vector_fault.S) | 第 3 个元素分别触发读缺页和写保护，核对原因、地址和 vstart。处理程序修改已完成的数据，验证恢复时跳过前两个元素 |
| [C 内建函数](../tb/programs/test_vector_c.c) | GCC 与 LLVM 生成的 79 元素乘加，逐元素比较标量结果，末组仅 3 个元素 |
| [关闭扩展](../tb/programs/test_vector_off.S) | 原标量 ISS 与 RTL 核对配置、加载和存储指令的非法指令异常 |

原标量 ISS 不认识向量指令，向量程序用独立模型和程序内校验。默认四组总线随机种子为 0、1、7、42。本次 GCC 15.2 和 LLVM 均通过。关闭扩展后 `make compare` 的 20 项结果与 [hybrid.csv](../flows/compare/hybrid.csv) 完全一致。

## 执行与边界

- 32 个 128 位向量寄存器，支持 m1、e8/e16 的 mf2 和 e8 的 mf4。同宽算术每拍处理最多 4 个元素。SEW 为 8、16、32 位时，满向量分别需要 4、2、1 个算术处理拍，另计启动和完成。掩码与尾部未激活元素保留原值。
- 支持 `vsetvl`、`vsetvli`、`vsetivli`，可读 `vl`、`vtype`、`vlenb`，可读写 `vstart`、`vxrm`、`vxsat` 和 `vcsr`。不支持的配置置 `vill` 并清零 VL。不支持的操作触发非法指令异常。
- 整数操作包括加减、反向减、最小/最大、与或异或、逻辑/算术移位、比较生成掩码、移动、合并、低位乘法和乘加。按各指令编码支持向量、标量或立即数形式。新增宽化乘加、归约、扩展、定点缩放和饱和截断，另有可选自定义四路点积。未实现通用重排、向量除法或浮点。
- 仅支持自然对齐、EEW=SEW 的连续 `vle8/16/32.v` 和 `vse8/16/32.v`，每次通过现有 MMU 和 L1D 传输一个有效元素。掩码关闭的元素不发请求。异常时保留已完成的元素并记录故障索引。写入沿用指令缓存失效机制，并保守清除 LR/SC 预留。
- 向量指令仅使用第一槽，等待旧指令排空，在 EX 等待整个操作完成，最后按一条指令退休。没有标量与向量并行执行，也没有独立 AXI 主口。

## 乘加微基准

[同一份汇编](../tb/programs/bench_vector.S)在启用向量的核心上计算 128 个 32 位整数的 `z = x * 37 + y`，两条路径均每轮处理 4 项并校验全部结果。I/D 各 4 KiB，关闭 L2。先各预热一次，再由 `rdcycle` 包围函数调用。向量长度在计时前设定。

| 路径 | 四次测量周期 | 平均周期 / 元素 |
|---|---|---:|
| 标量四路展开 | 708、710、709、709 | 5.54 |
| 向量 | 2,363、2,363、2,363、2,363 | 18.46 |

向量版耗时为标量的 3.33 倍。向量加载、存储和乘加分别占用 EX 640、192、96 周期。剩余 1,435 周期包含标量控制、取指、流水线排空和提交等待，不能全部归因于访存。下一步优先减少相邻向量指令间的排空，再合并同一缓存行内的连续访问。保持跨页恢复和掩码测试作为验收条件。

## 面积与时序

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
