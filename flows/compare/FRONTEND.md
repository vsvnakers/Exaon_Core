# 八级取指前端与 P1 对比

下文的 dev 指 `eefe7aa`，复现旧版脚本请使用该提交。新版见[混合预测与 L1 回填](HYBRID.md)。

对照为 `p1-v1.0`（`1ab3a99`）。两版均为八级顺序双发射，取指突发开启，L2 和 Zba/Zbb 关闭。保持相同的编译器、镜像、总线延迟和计数窗口。独立 CPU 的面积和时序不含 [FPGA 封装](../fpga/README.md)。

## 同频结果

| I/D 各自容量 | CoreMark 周期 P1 → dev | CoreMark 吞吐量 | Embench 19 项几何平均 |
|---|---:|---:|---:|
| 4 KiB | 853,048 → 852,694 | +0.042% | +0.725% |
| 8 KiB | 847,568 → 847,146 | +0.050% | +0.871% |

[两档逐项周期](frontend_l1.csv)由同一脚本重新构建两版并测量。两档各有 13 项加速、4 项持平、3 项回退。4 KiB 复跑与 [P1 归档](eight.csv)和[本次计数](frontend.csv)逐项同周期。20 个程序的 SHA-256、退休指令数、CRC 和 CVA6 周期数也与[历史基线](pipeline.csv)一致。

4 KiB 配置下，`statemate`、`slre` 和 `nsichneu` 分别提升 5.25%、4.02% 和 3.78%。`qrduino`、`picojpeg` 和 `md5sum` 分别下降 0.030%、0.017% 和 0.012%。合计 8,077,458 次分支解析中，误预测从 1,055,873 降至 948,606，减少 10.16%。ID 空闲周期减少 3.44%，I-Cache 缺失次数反而增加 0.30%。这些计数为原始总和，受长程序权重影响。

## 改动与代价

- IF 在同拍预测请求被接受后保存目标地址，把顺序递增推迟到下一拍，在响应宽度确定前并行生成候选地址。等待请求、跨字压缩指令与冲刷由独立的取指流测试覆盖。
- 条件分支直接从指令计算目标，方向表用 256 个两位计数器和五位短标签。间接跳转独享 32 项完整标签目标表。短标签冲突可能改变预测，EX 仍核对实际方向和目标。测试的 512 项方向表搭配 16 项间接表时，`tarfind` 下降约 13%，因此选型同时考察了两张表的容量和索引。
- I-Cache 在响应被接收时更新最近使用状态。若同时有同组缺失，替换逻辑旁路本拍的命中结果。该改动缩短写入路径，缓存容量和行大小保持不变。

## 面积、关键路径和频率

使用相同的 Yosys、ABC、OpenROAD、Nangate45 典型角和 256×32 FakeRAM。两版均使用 `l1-sram`，统计包含宏的设计面积。P1 复用已核对源文件和物理脚本的原始 CTS 数据库。每个版本在自己的 CTS 检查点上独立执行 5 ns 和 4.5 ns 修复，输入输出延迟保持目标周期的 20%。

| L1 | 版本 | CTS 后修复前 5 ns 建立余量 | 5 ns 修复后面积 µm² | 5 ns 修复后估算 MHz |
|---|---|---:|---:|---:|
| 4 KiB | P1 | −0.6402 ns | 371,447 | 203.31 |
| 4 KiB | dev | +0.0480 ns | 325,370 | 203.66 |
| 8 KiB | P1 | −0.7446 ns | 541,626 | 202.01 |
| 8 KiB | dev | −0.2069 ns | 496,501 | 202.02 |

| L1 | 版本 | 4.5 ns 修复后面积 µm² | 建立 / 保持余量 ns | 估算 MHz |
|---|---|---:|---:|---:|
| 4 KiB | P1 | 371,526 | +0.0498 / +0.0873 | 224.71 |
| 4 KiB | dev | 325,401 | +0.0492 / +0.0816 | 224.68 |
| 8 KiB | P1 | 541,838 | +0.0501 / +0.0875 | 224.73 |
| 8 KiB | dev | 496,551 | +0.0544 / +0.0873 | 224.94 |

两种目标修复后的建立时间总负裕量均为零。4.5 ns 下，两档面积分别减少 12.42% 和 8.36%，频率变化分别为 −0.013% 和 +0.093%。若用各自估算频率换算，Embench 吞吐量约提升 0.71% 和 0.97%。

4.5 ns 是本次验证的最紧目标，对应 222.22 MHz。表中更高的频率是工具按修复后关键路径估算的结果。修复目标带 0.05 ns 余量，两版都接近目标，不能据此确定极限频率。未完成布线、寄生提取、多角签核或 FPGA 实板测频。4.5 ns 下两档最慢路径都从 `u_ifetch.issue_pc` 到 `u_ifetch.ic_base`，下一步可检查第二条指令的 PC 生成与目标选择。

## 回归与复现

`make bench-soc` 完成 29 × 20 个用例。8 KiB 时双设备加 DMA 并发相对同配置空载，CoreMark 和 Embench 分别下降 0.087% 和 0.395%。Linux 游戏八组像素流哈希一致。8 KiB 下软件和 2D 绘制不限帧分别为 136.22 和 865.18 FPS，30 FPS 限帧下 PID 1 占用分别为 24.89% 和 6.54%。游戏使用 10 MHz 仿真时基。

按[比较流程](README.md)准备子模块及工具链，确保本地有 `p1-v1.0` 标签。以下命令从仓库根目录运行。

```sh
make test test-cache test-l2 test-zb test-fpga check-banks
make compare
python3 flows/compare/frontend.py
make bench-soc test-video test-warp test-seip
make linux-image
make bench-video
```

运行[物理流程](../openroad/README.md)时使用空输出目录。示例将 P1 解包至构建目录，不切换开发分支。

```sh
set -eu
mkdir -p build/ppa/p1 build/ppa/dev
git archive p1-v1.0 rtl | tar -x -C build/ppa/p1
for version in p1 dev; do
    src="$PWD/rtl"
    if [ "$version" = p1 ]; then src="$PWD/build/ppa/p1/rtl"; fi
    for bits in 7 8; do
        dir="$PWD/build/ppa/$version/l1-$bits"
        RTL_DIR="$src" PPA_DIR="$dir" L1_BITS="$bits" bash flows/openroad/measure.sh l1-sram
        bash flows/openroad/close.sh "$dir"
        bash flows/openroad/retime.sh "$dir" "$dir-45" 4.5
    done
done
```
