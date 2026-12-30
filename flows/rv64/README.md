# RV64 整数核验证

RV32 快照见 [rv32-v1.0](https://github.com/vsvnakers/Exaon_Core/tree/rv32-v1.0)。在 `dev` 运行以下命令，复用项目 Ubuntu、LLVM 18、Verilator 和 QEMU 镜像构建流程。

```sh
make docker-rv64
# 本机有相应编译器、Verilator 和 qemu-riscv64 时任选一条
make test-rv64 TOOLCHAIN=gcc RV_PREFIX=riscv-none-elf-
make test-rv64 TOOLCHAIN=llvm LLVM_BIN=/usr/lib/llvm-18/bin
```

测试分别编译 `-march=rv64im` 和 `-march=rv64imc`，使用 LP64、medany。QEMU 用户模式运行 ELF，RTL 从同一 ELF 提取的裸机镜像启动。程序入口为 `0x1_0000_0000`，结果区为 `0x1_0001_0000`。QEMU 通过 write 导出 2048 个 64 位结果，RTL 在第一条 ECALL 停机，测试平台逐字节比较内存。种子 0 使用零等待，1、7、42 注入取指和数据背压。另测非法编码、未对齐读写和断点。GCC 15.2 和 LLVM 18 均已通过。此测试没有验证 Linux 系统调用或完整 ISA 合规性。

## RTL 接口

[exn_core64](../../rtl/rv64/exn_core64.v) 使用 [独立文件列表](../../rtl/rv64/filelist.f)，默认复位 PC 为 `0x80000000`。与 RV32 共享 XLEN 可配置的寄存器堆、立即数、ALU、分支、压缩译码和基四除法器。OP-32 和 OP-IMM-32 先检查原始编码，再复用原有译码器。W 指令结果统一符号扩展，64 位立即数移位保留第六位。

- 同步高有效复位。取指和数据端口均在 valid 和 ready 同时有效的上升沿完成一次传输。每次只执行一条指令，访问完成后才开始下一条。
- 取指端返回从半字对齐 PC 开始的 32 位指令窗口，包括跨字情况。数据端地址为实际字节地址，size 为字节数的以 2 为底的对数。读数据返回所在的完整 8 字节小端对齐字，写数据按字节通道移位，wstrb 为零表示读。
- 非法指令、未对齐访存、EBREAK 和 ECALL 保持故障 PC 并输出 halted 和 cause。当前没有总线错误输入、特权级陷入或中断。

该验证核按取指、执行和必要的除法等待状态顺序运行，乘法为组合实现。默认 RV32 八级双发射 CPU、SoC 和 FPGA 顶层保持现状。后续迁移八级数据通路时，优先打通 64 位 PC、旁路、记分牌与提交，再接入缓存、AXI、原子操作、CSR 和 Sv39。RV32 的向量实现尚未连接 RV64。当前无 RV64 物理时序或性能结论。
