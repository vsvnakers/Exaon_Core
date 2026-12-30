#!/usr/bin/env bash
# Run from a checkout with the RV32 release tag and the RV64 worktree history.
set -euo pipefail
cd "$(dirname "$0")/../../.."
perf=flows/rv64/perf
mkdir -p build/ipc
work=$(mktemp -d "$PWD/build/ipc/references.XXXXXXXX")
cleanup() {
    for tree in "$work"/*; do
        if [[ -f "$tree/.git" ]]; then git worktree remove "$tree"; fi
    done
    rmdir "$work"
}
trap cleanup EXIT
git worktree add --detach "$work/old" 41b3cdc8c39f97bda3d5f7a1cf2d5220e545560f
git worktree add --detach "$work/p0" 8590869e83d3b8edde47e3f4bc7dacafe79f48f9
git worktree add --detach "$work/p1" 83fcfe380d71ef057705ef78f9698191b1371e4f
git worktree add --detach "$work/p2" de3822bd9c8dff92d8c310ec361420dea636d379
git worktree add --detach "$work/rv32" rv32-v1.0
bash flows/compare/programs.sh rv64
for variant in old p0 p1 p2; do
    SOURCE_ROOT="$work/$variant" bash "$perf/build.sh" "$variant"
done
BASE32="$work/rv32" bash "$perf/build.sh" rv32
for variant in cv new nopred nopref l1small l1large bypass nostream cluster; do bash "$perf/build.sh" "$variant"; done
python3 "$perf/run.py" old p0 p1 p2 rv32 cv new nopred nopref l1small l1large bypass nostream cluster
python3 "$perf/report.py"
