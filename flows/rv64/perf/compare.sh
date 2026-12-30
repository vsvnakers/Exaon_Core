#!/usr/bin/env bash
# Run from a checkout with the RV32 release tag and pre-split RV64 commit.
set -euo pipefail
cd "$(dirname "$0")/../../.."
perf=flows/rv64/perf
mkdir -p build/ipc
work=$(mktemp -d "$PWD/build/ipc/references.XXXXXXXX")
cleanup() {
    for tree in "$work/rv32" "$work/old"; do
        if [[ -f "$tree/.git" ]]; then git worktree remove "$tree"; fi
    done
    rmdir "$work"
}
trap cleanup EXIT
git worktree add --detach "$work/old" dcd94a45c5a5a31e062d4b1b825fcb52ffb64ad8
git worktree add --detach "$work/rv32" rv32-v1.0
bash flows/compare/programs.sh rv64
SOURCE_ROOT="$work/old" bash "$perf/build.sh" old
BASE32="$work/rv32" bash "$perf/build.sh" rv32
for variant in cv new nopred nopref l1small l1large; do bash "$perf/build.sh" "$variant"; done
python3 "$perf/run.py" old rv32 cv new nopred nopref l1small l1large
python3 "$perf/report.py"
