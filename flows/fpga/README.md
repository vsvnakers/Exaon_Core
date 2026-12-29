# FPGA 接入与串口启动

[exn_fpga_top](../../rtl/fpga/exn_fpga_top.v) 是单核八级 CPU 的可选 Verilog-2005 封装。板级工程负责时钟、管脚、DDR 控制器、PCIe 硬核、复位和跨时钟域转换。已有的 `exn_axi4_top` 和包含 GPU/NPU 端口的 `exn_soc` 仍可独立使用。

## 先跑仿真

从仓库根目录执行，使用与 [CPU 回归](../verilator/README.md) 相同的 GCC 或 LLVM 工具链。

```sh
make test-fpga
make synth-fpga
```

第一条命令先运行 Verilator lint 和 Icarus Verilog-2005 展开，再运行两段 RV32 程序。测试程序验证 DDR 突发、两个独立的 AXI4-Lite 目标、地址与写数据分开握手、字节选通、串口回环及 DECERR。第二段程序是上板用的 [hello.S](hello.S)，测试台独立采样 TX 并从 RX 送入一个字符检查回显。DDR 使用仿真存储器，PCIe 使用寄存器模型。仿真没有执行 DDR 校准或 PCIe 链路训练。

第二条命令可选，调用 Yosys 的 `synth_xilinx -family xc7 -noiopad`，结果在 `build/fpga/xc7.log`。默认每侧 4 KiB L1 时，Yosys 0.68 估算 19,078 个 LC、6 个 RAMB18E1 和 4 个 DSP48E1。该资源估算不含板载 IP、引脚和布线。FuseSoC 用户也可以运行 `fusesoc --cores-root . run --target=lint_fpga exaon:core:exaon_core`。如果本地 `build/` 下还有旧版源码，先用 `touch build/FUSESOC_IGNORE` 排除重复清单。

## 最小上板步骤

1. 将 [CPU 文件列表](../../rtl/filelist.f) 和 [封装文件列表](../../rtl/fpga/filelist.f) 中的 RTL 加入工程。在 Tcl 环境中运行 `source flows/fpga/sources.tcl` 可获得绝对路径列表 `$exn_sources`。在板级顶层实例化 `exn_fpga_top`。不要将 OpenROAD 的 FakeRAM 替换文件加入 FPGA 工程。
2. 连接 DDR 的 AXI 从口和 UART 的逻辑电平 TX/RX。暂时不用 PCIe 或其他外设时，把 `ENABLE_PCIE` 或 `ENABLE_IO` 设为 0，对应输入接零。RX 空闲电平为高。按实际输入时钟设置 `CLK_HZ`，按板卡手册配置时钟约束、管脚和 I/O 电压。
3. 运行 `make fpga-hello`。保持 `boot_ready=0`，释放板级复位，等 DDR 就绪后用独立加载器将 `build/fpga/hello.bin` 写入控制器侧的 `DDR_BASE`。小容量验证可用支持四拍 INCR 的 AXI BRAM 代替 DDR，预装 `hello.hex`，每行一个 32 位小端字。板上镜像至少覆盖程序、常量和末尾整条 16 字节缓存行。
4. 确认加载写响应全部完成，再置 `boot_ready=1` 并保持。默认 UART 使用 115200、8N1。终端会收到 `EXAON` 和换行，随后回显输入字符。若没有输出，先检查 `cpu_reset_n`、首个 DDR 读地址、`debug_pc`、`bus_fault` 和 `uart_rx_error`。

## 总线和地址

| CPU 物理地址 | 端口 | 接入约定 |
|---|---|---|
| `0x80000000–0x8fffffff` | `m_ddr_*` | AXI4，32 位地址与数据，4 位 ID 固定 0，INCR，最多四拍。输出地址等于 `DDR_BASE + (CPU 地址 − 0x80000000)` |
| `0x60000000–0x6fffffff` | `m_pcie_*` | AXI4-Lite 主口，接 PCIe 桥的控制寄存器或出站窗口。CPU 发起访问 |
| `0x40000000–0x4fffffff` | `m_io_*` | AXI4-Lite 主口，可接 GPIO、SPI、I²C、定时器或下游互连 |
| `0x10000000` | `uart_tx`、`uart_rx` | 内部 16550 寄存器，字节间距 1，PLIC 源 1 |
| `0x02000000`、`0x0c000000` | 内部 | CLINT、PLIC，沿用 CPU 映射 |

两个 Lite 口输出窗口内的字对齐偏移，写入由 WSTRB 指定字节，读取返回整个 32 位字。仅支持单拍。禁用或未映射的外部窗口在本地返回 DECERR。已启用的从设备必须响应，封装没有超时机制。总线允许一笔读与一笔写并发。地址在 CPU 内部保持到 RLAST 或 B，因此 W 和 AW 可以分开完成。使用更宽 DDR 接口时请接入 AXI 位宽转换器。默认 `DDR_BASE=0`，所选基址应按 4 KiB 对齐并保留完整窗口。实际可用范围由后端存储容量限定。

所有总线使用同一个 `clk`。不同频率的 DDR 或 PCIe 用户接口需要外部 AXI 时钟转换。外部 `rst_n` 低有效，`boot_ready` 经两级寄存器后释放 CPU，运行期间保持为高。重新加载前应先停止事务并协调总线复位。加载器和 DDR 控制器须能在 CPU 保持复位时工作。

`L1_BITS=7` 对应 I/D 各 4 KiB，8 对应各 8 KiB。默认 `RESET_PC=0x80000000`、`CLK_HZ=50000000`、`MTIME_DIV=CLK_HZ/1000000`，计时器分频须大于零。UART 以最接近的整数时钟周期数采样，每位至少 4 个周期，默认 434 个周期。波特率由参数 `BAUD` 固定，软件写 DLL/DLM 不改变引脚速率。发送忙时 THR 写入等待，接收帧错误或溢出会置位 `uart_rx_error`，复位清除。

PCIe 端口未提供物理差分信号、配置空间、主机入站 DMA 或 MSI。若由主机经 PCIe 预装镜像，可将板级 DMA 主口和 CPU 的 DDR 主口接到同一个 AXI 互连。运行期不能假定 DMA 与 CPU L1 自动一致。扩展外设当前采用轮询。此封装不包括图形 SoC 的 DMA、共享缓存和显示模块。
