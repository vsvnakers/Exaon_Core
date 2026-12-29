# 在 Exaon 上运行 Star Ferry

这是一个最小 Linux 图形系统。仿真器把 RustSBI、设备树和 Linux 6.6 Image 加载到 Exaon 的 64 MiB RAM。内核打开内置 initramfs 中的 `/dev/console`，再以用户态 PID 1 运行 [游戏](game.c)。程序使用 RV32 Linux 系统调用，不需要目标机 libc、BusyBox 或桌面环境。CPU 负责游戏逻辑、碰撞和计分，默认由 2D 引擎绘制。可切换为 CPU 绘制以对照。

## 构建和运行

从项目根目录运行。主机需安装 Git、Make、Verilator 5、C++17、Python 3.9+、Rust、RISC-V objcopy（或 LLVM objcopy）、Docker、curl 和 shasum。首次下载 Linux 源码约 134 MiB。游戏和内核不依赖对比测试子模块。

```sh
rustup target add riscv32imac-unknown-none-elf
make linux-image
make linux-demo
make bench-video
make play
```

- `make linux-image` 用 [kernel.sh](kernel.sh) 校验 Linux 6.6 源码的 SHA-256，在临时容器内解压、打补丁并交叉编译。产物为 `build/os/Image` 和 `build/os/exaon.dtb`。更改内核配置、DTS 或游戏后重新执行。
- 已有 Linux 编译环境也可以运行 `LINUX_SRC=/tmp/linux-6.6 bash sw/linux/demo/build.sh`。请用独立的源码副本，脚本会改动内核源码和配置。[Dockerfile](Dockerfile) 列出了依赖。裸机 GCC 生成 RV32 代码，支持共享库的 Linux 链接器负责 vDSO。
- `make linux-demo` 使用新 SoC 顶层启动 RustSBI，运行到串口出现 `STAR FERRY FRAME 4` 后退出。用 `python3 sw/linux/demo/view.py --png build/os/game.png` 导出仿真器实际收到的最后一帧。
- `make bench-video` 用相同镜像测两种 L1 容量、两种绘制路径和两种帧率模式，校验完整像素序列。详见[结果和接口](../../../flows/video/README.md)。
- `make play` 启动持续运行的模拟器。打开 [本机查看器](http://127.0.0.1:8765/)，按 ↑ 或 ↓ 接管飞船，收集绿色能源、避开红色陨石。R 重置，A 自动驾驶。关闭页面 10 秒后模拟器暂停，重新打开页面即可继续。终端按 Ctrl+C 结束。端口冲突时可在 `make linux-soc` 后运行 `python3 sw/linux/demo/view.py --port 8766`。

本地八级 CPU、8 KiB I/D、64 KiB L2、256 KiB SLC 配置从复位到第四帧输出末拍用 81,169,354 周期。访存并发见[独立测试](../../../flows/soc/README.md)。

## 显示接口和限制

`0x41000000–0x41003fff` 由 [RTL 显示控制器](../../../rtl/soc/exn_video.sv)处理。每帧先完整绘制后缓冲，再提交给扫描端。仿真器接收每拍四个 RGB332 像素的硬件流，检查帧边界后发布给浏览器。查看器将自动、上、下、重置、手动保持分别编码为 0 至 4。只有交互模式限制主机播放速度。

给 `make linux-demo` 打印的仿真命令加 `--software` 可使用软件绘制。切换渲染器不需要重编内核。游戏通过 `/dev/mem` 操作寄存器，仅适合受控仿真。当前没有 DRM 驱动、物理面板或 Linux 桌面。

Linux 6.6 的 RV32 配置需要 `CONFIG_NONPORTABLE=y`。原版内核启动会主动执行非对齐访存测速，当前 CPU 产生地址非对齐异常，RustSBI 不做软件模拟。此演示专用的[小补丁](aligned-only.patch)把该能力标记为不支持并跳过测速。依赖非对齐访问的程序仍可能收到 SIGBUS。若要诊断异常，可在 `make linux-demo` 打印出的仿真命令后添加 `--trace-traps`。
