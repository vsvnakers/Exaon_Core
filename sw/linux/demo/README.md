# 在 Exaon 上运行 Star Ferry

这是一个最小 Linux 图形系统。仿真器把 RustSBI、设备树和 Linux 6.6 Image 加载到 Exaon 的 64 MiB RAM。内核打开内置 initramfs 中的 `/dev/console`，再以用户态 PID 1 运行 [游戏](game.c)。程序使用 RV32 Linux 系统调用，不需要目标机 libc、BusyBox 或桌面环境。游戏逻辑、碰撞、计分和像素绘制都由 Exaon CPU 执行。

## 构建和运行

从项目根目录运行。主机需安装 Git、Make、Verilator 5、C++17、Python 3.9+、Rust、RISC-V objcopy（或 LLVM objcopy）、Docker、curl 和 shasum。首次下载 Linux 源码约 134 MiB。游戏和内核不依赖对比测试子模块。

```sh
rustup target add riscv32imac-unknown-none-elf
make linux-image
make linux-demo
make play
```

- `make linux-image` 用 [kernel.sh](kernel.sh) 校验 Linux 6.6 源码的 SHA-256，在临时容器内解压、打补丁并交叉编译。产物为 `build/os/Image` 和 `build/os/exaon.dtb`。更改内核配置、DTS 或游戏后重新执行。
- 已有 Linux 编译环境也可以运行 `LINUX_SRC=/tmp/linux-6.6 bash sw/linux/demo/build.sh`。请用独立的源码副本，脚本会改动内核源码和配置。[Dockerfile](Dockerfile) 列出了依赖。裸机 GCC 生成 RV32 代码，支持共享库的 Linux 链接器负责 vDSO。
- `make linux-demo` 使用新 SoC 顶层启动 RustSBI，运行到串口出现 `STAR FERRY FRAME 4` 后退出。用 `python3 sw/linux/demo/view.py --png build/os/game.png` 导出仿真器实际收到的最后一帧。
- `make play` 启动持续运行的模拟器。打开 [本机查看器](http://127.0.0.1:8765/)，按 ↑ 或 ↓ 接管飞船，收集绿色能源、避开红色陨石。R 重置，A 自动驾驶。关闭页面 10 秒后模拟器暂停，重新打开页面即可继续。终端按 Ctrl+C 结束。端口冲突时可在 `make linux-soc` 后运行 `python3 sw/linux/demo/view.py --port 8766`。

本地测试的 4 KiB I/D、64 KiB L2、256 KiB SLC 配置从复位到第四帧用约 9106 万周期。实际等待时间取决于仿真主机。两路加速器端口在 Linux 测试中空闲。并发访存由[独立测试](../../../flows/soc/README.md)覆盖。

## 显示接口和限制

| 物理地址 | 访问 | 数据 |
|---|---|---|
| `0x41000000–0x410027ff` | 写 | 128×80 RGB332，每个 32 位小端字含四个像素 |
| `0x41003000` | 写 | 帧序号，写入后原子发布整帧 |
| `0x41003004` | 读 | 0 自动，1 上，2 下，3 重置，4 手动保持 |

查看器只显示模拟器收到的像素并回传按键。该设备由 [Verilator 内存模型](../../../tb/exn_linux_main.cpp) 在传入 `--display` 时提供。当前没有硬件扫描输出、GPU 渲染、DRM 驱动或 Linux 桌面。用户程序通过 `/dev/mem` 访问设备，仅用于受控仿真。

Linux 6.6 的 RV32 配置需要 `CONFIG_NONPORTABLE=y`。原版内核启动会主动执行非对齐访存测速，当前 CPU 产生地址非对齐异常，RustSBI 不做软件模拟。此演示专用的[小补丁](aligned-only.patch)把该能力标记为不支持并跳过测速。依赖非对齐访问的程序仍可能收到 SIGBUS。若要诊断异常，可在 `make linux-demo` 打印出的仿真命令后添加 `--trace-traps`。
