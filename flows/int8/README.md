# RV32 整数推理算子与双路 L3

在仓库根目录运行 `make docker-int8`。只需要 Docker 和 make，无需 RISC-V 工具链、Rust、模型文件、Git 子模块或宿主机编译产物。也可以直接运行下列命令。

```sh
docker build -f flows/int8/Dockerfile -t exaon-int8:dev .
docker run --rm --network=none exaon-int8:dev
docker run --rm --network=none exaon-int8:dev make bench-int8 bench-vector
```

[镜像](Dockerfile)使用按摘要指定的 Ubuntu 24.04，安装 LLVM 18、LLD、Verilator、Icarus、Yosys 和 QEMU 用户模式，并复制源码。首次构建需要访问 Ubuntu 软件源，发行版包的补丁版本可能更新。修改源码后重新构建，软件包安装层可复用。默认命令在容器内编译并执行 `make test-int8 test-zve`。容器退出后删除临时结果。全套 CoreMark、Embench 和 OpenROAD 另用原有[对比环境](../compare/README.md)与[物理流程](../openroad/README.md)。

本机已安装工具时可用 `make test-int8 TOOLCHAIN=llvm`。GCC 需要支持 RVV intrinsics，示例为 `make test-int8 TOOLCHAIN=gcc RV_PREFIX=riscv-none-elf-`。汇编使用标准 `rv32imac_zicsr_zve32x_zvl128b` 目标和 ILP32 ABI，硬件边界见[向量说明](../../docs/vector.md)。

## 指令和接口

开启 `EXN_VECTOR`。下表的标准操作按 [RISC-V V 规范](https://docs.riscv.org/reference/isa/unpriv/v-st-ext.html)使用对应的向量、标量或立即数形式，ELEN 限制为 32。混合宽度、归约和定点通路在流水线填满后每拍处理一个元素。定点缩放和饱和指令有一拍准备开销，分数乘法需要两拍。详见[向量时序优化](../../docs/vector.md#向量关键路径优化)。

| 操作 | 指令及限制 |
|---|---|
| 宽化乘法 | `vwmul`、`vwmulu`、`vwmulsu`，8→16 或 16→32 |
| 宽化乘加 | `vwmacc`、`vwmaccu`、`vwmaccsu` 和仅限 vx 的 `vwmaccus`。结果按双倍位宽回绕 |
| 整数归约 | `vredsum/and/or/xor/min/minu/max/maxu`、`vwredsum[u]`。初值取 vs1[0]，非零 vstart 触发非法指令 |
| 扩展 | `vsext.vf2/vf4`、`vzext.vf2/vf4`，包括 8→32 |
| 定点 | `vssra`、`vssrl`、`vsmul`、`vnclip`、`vnclipu`。vxrm 依次支持 RNU、RNE、RDN、ROD。vxsat 在有效元素饱和后保持置位，软件可清零，vcsr 提供组合视图 |

8 位的 `vwmacc` 只累加到 16 位，多项乘加很容易溢出。使用[标准 C 实例](../../tb/programs/test_int8_c.c)的 INT8 乘积加 INT32 宽化归约，或先扩展到 INT16，再用宽化乘加。

## 自定义四路点积

同时定义 `EXN_VECTOR` 和 `EXN_DP4A`。FuseSoC 可以同时传 `--EXN_VECTOR --EXN_DP4A`。在 e32 下，每个有效元素把两个源字各拆为四个有符号 INT8，逐字节相乘后累加进原有 INT32 目的元素，按 32 位回绕。满向量的四条 Lane 在一个运算拍合计处理 16 对字节。访存、发射和退休另计。

| 31:26 | 25 | 24:20 | 19:15 | 14:12 | 11:7 | 6:0 |
|---|---|---|---|---|---|---|
| 0 | vm | vs2 | vs1 | 0 | vd | CUSTOM-0 (0x0b) |

例如 `.word 0x0221820b` 表示 v4 累加 v2 和 v3 的四路点积。该指令独立于 RVV，关闭开关会触发非法指令。没有修改编译器。可直接链接 [dot.S](dot.S) 中的 `int32_t exn_dot_i8(const int8_t *a, const int8_t *b, uint32_t n)`。调用前开启 VS，函数会修改 vl、vtype 和 v2–v5。未按四字节对齐时走标量路径，末尾不足 16 字节时逐项处理。

## 验证与测量

- [C++ 对照](../../tb/exn_vector_tb.cpp)保留 5,760 组原有算术测试，新增 6,144 组标准操作和 64 组自定义点积，检查掩码、尾部、接续执行、跨寄存器和舍入饱和。
- [整核汇编](../../tb/programs/test_int8.S)对照标量、宽化归约和点积，核对 CSR、非法分组和关闭自定义指令时的异常。C 程序使用 67 个元素验证尾部处理。
- [点积微基准](../../tb/programs/bench_int8.S)在相同 CPU 上预热后测量 256 对有符号字节，I/D 各 4 KiB，L2 关闭。标量按四路展开，两条向量路径都用对齐的 32 位加载。`rdcycle` 只包围调用。另测长度 0 到 33 和未对齐输入。
- [SoC 验证](check_soc.py)使用 8 KiB L1、64 KiB L2、512 KiB 双路 L3。分别在空载及双设备流量发生器和 DMA 同时运行时核对点积与退休数。这里的 cycles 包括启动、预热和正确性检查。

### c320b45 向量 P0 结果

在 Apple Silicon 上构建镜像，以 `--network=none` 从源码运行，容器内为 Clang 18.1.3 和 Verilator 5.020。测试使用 0、1、7、42 四个总线随机种子。本机 LLVM 与容器结果一致。GCC 15.2 也通过整核测试，代码布局与周期略有差异。

| 256 元素点积 | c15a484 平均周期 | 向量 P0 平均周期 | 同频加速 |
|---|---:|---:|---:|
| 标量四路展开 | 1118.5 | 1118 | 1.00× |
| RVV 宽化乘法和归约 | 2395 | 1127 | 2.13× |
| 自定义打包点积 | 1038 | 453 | 2.29× |

两版使用相同的 LLVM 镜像，SHA-256 为 `b9f82008604677da47e58e1b10f80941890081fc9e7d1f1020a076e7a3cc8c8e`。P0 每条路径的四次周期相同。自定义路径的同频吞吐量为本版标量的 2.47 倍。标准路径仍多用 9 周期，其 EX 加载占用保持 320 拍，算术占用从 727 降到 726 拍。主要节省来自取消向量指令之间的排空。参见[字节访存与分组旁路对照](../../docs/vector.md)。

SoC 整个测试程序空载用 26,081 周期，并发用 26,166 周期，两次均退休 23,120 条指令，点积为 0x14680。这里包含预热、标量和正确性校验，不能将内核加速比外推到模型推理。

### 共享缓存

保留直接映射的 256 KiB L3 为默认配置。启用 `SLC_TWO_WAY=1` 后，`SLC_BITS=13` 为双路 256 KiB，`SLC_BITS=14` 为双路 512 KiB。详见 [SoC 设置与软件一致性要求](../soc/README.md)。L3 不包含在下方独立 CPU 面积里。

- [冲突测试](../../tb/exn_fabric_tb.sv)用缩小的缓存验证两个设备交替访问同一组的两条不同缓存行。直接映射命中 0/16，双路命中 14/16。DMA 写入分别使两路的匹配行失效。
- [容量测试](../../tb/exn_l3_capacity_tb.sv)两次顺序读取相同的 384 KiB 数据。第二轮直接映射 256 KiB 命中 8,192/24,576，双路 512 KiB 命中 24,576/24,576。这里同时改变容量和相联度，只测缓存行命中。
- `make bench-soc` 的 33 × 20 个用例通过。I/D 各 8 KiB、首拍 12 周期时，双路 512 KiB 与同条件直接映射 256 KiB 的 20 个程序在空载、双设备并发下周期逐项相同。等容量的双路 256 KiB 仅在并发时让 tarfind 少用 40 周期。本次没有增加或测试 L4。
- `make compare` 的默认标量结果与 [hybrid.csv](../compare/hybrid.csv) 一致，镜像哈希与 [pipeline.csv](../compare/pipeline.csv) 一致。

### 独立 CPU 面积与时序

同一 [OpenROAD 流程](../openroad/README.md)对照不同版本，采用 Nangate45 典型角和 256×32 FakeRAM，I/D 各 4 KiB，关闭 L2 与 Zba/Zbb。面积包含 L1 宏，不包含 SoC、共享 L3 或其他设备。

| 版本 | 5 ns 修复前建立余量 | 修复后面积 µm² | 建立 / 保持余量 ns | 估算 MHz |
|---|---:|---:|---:|---:|
| e057a21 向量版 | −2.1664 ns | 430,774 | +0.0546 / +0.0875 | 202.21 |
| c15a484 向量加自定义点积 | −2.4260 ns | 470,339 | +0.0475 / +0.0873 | 201.92 |
| c320b45 向量 P0 加自定义点积 | −1.8359 ns | 486,990 | +0.0478 / +0.0861 | 201.93 |

对照重跑 c15a484 和 c320b45，均启用自定义点积。P0 修复后面积增加 16,651 µm²（3.54%）。两版建立时间总负余量为零，均达到 200 MHz 目标。估算频率仅差 0.01 MHz，性能提升来自周期减少。P0 修复后最慢路径由 `u_core.ex_inst[26]` 到 `u_core.u_vector.vr[16][103]`，后续可检查向量译码到写回的组合路径。频率使用布局寄生估计，未做布线和多角签核。

以下命令从 P0 版本复现与 c15a484 的对比，每次使用新输出目录。测量后续 Zve32x 改动时，将基线替换为 c320b45。

```sh
set -e
mkdir -p build/measure-int8/base
git archive c15a484 rtl | tar -x -C build/measure-int8/base
for version in base p0; do
    src="$PWD/rtl"
    if [ "$version" = base ]; then src="$PWD/build/measure-int8/base/rtl"; fi
    dir="$PWD/build/measure-int8/ppa-$version"
    VECTOR=1 DP4A=1 RTL_DIR="$src" L1_BITS=7 PPA_DIR="$dir" bash flows/openroad/measure.sh l1-sram
    bash flows/openroad/close.sh "$dir"
done
```
