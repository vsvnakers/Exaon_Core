# CPU 版本与开发流程

所有新功能、修复和文档更新都在 `dev` 提交。当前 RV64 主线保留 [P4 八级双发射](../flows/rv64/README.md) 作为系统默认配置，在同一分支研发 [Exaon Quasar 乱序核](../flows/x1/README.md)。RV32 只维护兼容性与回归。`main` 保持原有用途。四个 `core/*` 分支方便浏览历史源码，与对应的带说明标签固定在同一提交，不跟随 `dev` 合并更新。

**Quasar** 是 RV64 乱序 CPU 的微架构名，**X1** 是第一代实现的工程编号。裸机提供四宽、六宽和八宽配置，Linux 系统提供双宽和八宽配置。

## Quasar P19 功能基线

P19 在 `dev` 上保留为可复测的开发节点，未创建发布标签或长期维护分支。[RTL 与回归用例](https://github.com/vsvnakers/Exaon_Core/commit/2ec7b7f50f925b75c4b5407066f8ae7dc9d15fc8)记录了单 hart 原子操作、浮点乱序发射和 Sv39 Linux 启动。[物理测量](https://github.com/vsvnakers/Exaon_Core/commit/219d9d6360940f1dfb80339279b55c45ded92abf)包含同一版 RTL 和后端脚本。双宽整核未通过 4 ns 建立时间检查，八宽整核频率待测。

复测时可执行 `git worktree add --detach ../Exaon-P19 219d9d6`，进入该目录后按[系统复现步骤](../flows/x1/README.md#系统接口与复现)准备依赖。新开发继续在 `dev` 上进行。

## 已发布快照

| 核心 | 流水线与发射 | 快照分支 | 固定标签 | 提交 |
|---|---|---|---|---|
| E1 | 五级单发射 | `core/e1` | [e1-v1.0](https://github.com/vsvnakers/Exaon_Core/tree/e1-v1.0) | `48eeb1b` |
| E2 | 六级顺序双发射 | `core/e2` | [e2-v1.0](https://github.com/vsvnakers/Exaon_Core/tree/e2-v1.0) | `3a7ff42` |
| P1 | 八级顺序双发射 | `core/p1` | [p1-v1.0](https://github.com/vsvnakers/Exaon_Core/tree/p1-v1.0) | `1ab3a99` |
| RV32 | 八级双发射，可选 Zve32x 和 DP4A | [core/rv32](https://github.com/vsvnakers/Exaon_Core/tree/core/rv32) | [rv32-v1.0](https://github.com/vsvnakers/Exaon_Core/tree/rv32-v1.0) | `e7f21cb` |

RV32 是开始 [RV64 验证](../flows/rv64/README.md)前的快照。该版通过 528 个 ACT4 Zve32x 程序，含向量与自定义点积的独立核在 5 ns 下通过布局后时序复核，见[计数与时序](vector.md#向量关键路径优化)。

E1 是引入双发射前最后一次提交。早期[性能报告](../flows/compare/RESULTS.md)的五级对照使用本地保存的 Scoreboard 实验版，RTL 与 E1 有差异，复测 E1 时应单独记录结果。E2 是引入八级前的最后一次提交。P1 包含 `d5d3012` 的八级 RTL 和后续说明，详见[六级与八级实测](../flows/compare/EIGHT.md)。

## 在主线旁边查看旧版

首次克隆直接选择开发分支。

```sh
git clone --branch dev https://github.com/vsvnakers/Exaon_Core.git
cd Exaon_Core
```

已有仓库可从 `dev` 创建独立工作目录。下面以 E1 为例，替换标签和目录名即可检查其他版本。

```sh
git fetch origin --tags
git worktree add --detach ../Exaon-E1 e1-v1.0
(cd ../Exaon-E1 && verilator --lint-only --top-module exn_axi4_top -f rtl/filelist.f)
git worktree remove ../Exaon-E1
```

E1、E2 和 P1 均通过 Verilator 5.054 的上述检查。E1 部分信号先引用后声明，本次 Icarus Verilog 的 Verilog-2005 展开检查未通过，E2 和 P1 通过。历史快照保留原始源码。

后续里程碑从已验证的 `dev` 提交创建新标签，保留旧标签的指向。更新本表时记录提交、验证范围和可对比的测试数据。
