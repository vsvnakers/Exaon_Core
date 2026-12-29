# RV32 Zve32x 验证

构建目标为 `rv32imac_zicsr_zve32x_zvl128b`，ILP32。RTL 使用 `EXN_VECTOR`，关闭自定义点积。测试覆盖范围见[向量说明](../../docs/vector.md)。

## 日常回归

`make docker-int8` 在 Ubuntu 24.04 镜像里执行定向测试和 QEMU 对照。已有工具链的 Linux 环境也可直接运行 `make test-zve TOOLCHAIN=llvm`。需要 Verilator、Python 3、Clang、LLD、LLVM objcopy 和 qemu-riscv32。本次使用 LLVM 18 和 QEMU 8.2.2。

[对照脚本](diff.py)使用固定随机种子，每批最多 64 条待测指令。QEMU 用户模式和 RTL 裸机程序使用相同操作数与运算序列。程序在每条指令前重置目的寄存器、舍入模式和饱和标志。QEMU 导出的结果被编入裸机镜像，在整核上逐字节核验，同时检查 vxsat。归约只比较首元素，掩码只比较有效位。失败时查看 `build/zve-diff/cases.txt` 中与返回码同号的用例，255 表示意外陷入。Sv32、VS 关闭及重启另由裸机测试验证。

## ACT4 和 Sail

[act.py](act.py)使用 [riscv-arch-test 的固定提交](https://github.com/riscv/riscv-arch-test/tree/5cea4c08876c1844c827a878987c8d2f8b8cd305)和 [Sail 0.17.1](https://github.com/riscv/sail-riscv/releases/tag/0.17.1)。只选择 RV32 非特权 Zve32x 测试计划。以 RVI20U32 为基础生成用于测试选择的 UDB 配置，Sail 采用 RV32 Integer、VLEN=128、ELEN=32、最大索引宽度 32。适配层将通过和失败分别映射到 a0=0 和 1 后执行 ebreak。RTL 仍用原有的整核测试平台，仿真 RAM 扩至 16 MiB，I/D 各 4 KiB。自检 ELF 提供参考值，关闭仅懂标量的内置 ISS。

在仓库根目录执行。安装 uv、Verilator 和 Python 3，将 xPack GCC 15.2 的 `riscv-none-elf-*` 与 `sail_riscv_sim` 放入 PATH。初次运行需要下载并生成测试，建议预留 20 GiB 临时空间。

```sh
set -eu
rev=5cea4c08876c1844c827a878987c8d2f8b8cd305
mkdir -p build/zve/riscv-arch-test-act4
curl -fLsS "https://codeload.github.com/riscv/riscv-arch-test/tar.gz/$rev" -o build/zve/act.tar.gz
tar xzf build/zve/act.tar.gz -C build/zve/riscv-arch-test-act4 --strip-components=1
JOBS=4 python3 flows/zve/act.py
# RTL 改动后复用自检 ELF
python3 flows/zve/act.py --replay
```

在 Apple Silicon 上，Sail 可通过 Linux 容器运行。下面的命令使用已构建的 INT8 镜像，在运行 act.py 之前执行。Linux x86 主机可以直接安装对应版本的 Sail。

```sh
mkdir -p build/zve/sail build/zve/actcfg
curl -fLsS https://github.com/riscv/sail-riscv/releases/download/0.17.1/sail-riscv-Linux-aarch64.tar.gz -o build/zve/sail.tar.gz
echo '6a322a627bbcb2fb378544521eede90f8a652bc018c41528774196618c9d39d8  build/zve/sail.tar.gz' | shasum -a 256 -c -
tar xzf build/zve/sail.tar.gz -C build/zve/sail --strip-components=1
dir="$PWD/build/zve"
docker run --rm -d --name exaon-zve-sail --network=none -v "$dir:$dir" -w "$dir" exaon-int8:dev sleep infinity
cat > "$dir/actcfg/sail_riscv_sim" <<SCRIPT
#!/bin/sh
exec docker exec exaon-zve-sail "$dir/sail/bin/sail_riscv_sim" "\$@"
SCRIPT
chmod +x "$dir/actcfg/sail_riscv_sim"
export PATH="$dir/actcfg:$PATH"
# 自检程序生成后用 docker stop exaon-zve-sail 停止容器
```

这套流程只对固定版本的测试计划负责，不涵盖完整特权架构、全 V、Linux 上下文切换或官方认证程序。
