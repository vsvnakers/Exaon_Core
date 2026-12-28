#!/usr/bin/env bash
# Only fetch the nested CVA6 modules needed by the RV32 simulation.
set -euo pipefail
cd "$(dirname "$0")/../.."

init_modules() {
    local parent=$1 dir
    shift
    git -C "$parent" submodule update --init --checkout --depth 1 -- "$@"
    for dir in "$@"; do
        if [[ -n $(git -C "$parent/$dir" status --porcelain --ignore-submodules=all) ]]; then
            echo "Local changes in $parent/$dir. Save them before benchmarking." >&2
            exit 1
        fi
    done
}

case ${1:-compare} in
    compare)
        init_modules . third_party/{coremark,embench-iot,cva6}
        init_modules third_party/cva6 core/cache_subsystem/hpdcache core/cvfpu
        init_modules third_party/cva6/core/cvfpu src/fpu_div_sqrt_mvp ;;
    peers)
        init_modules . third_party/{ibex,cv32e40p,cv32e40x,scr1} ;;
    *) echo "Usage: bash flows/compare/deps.sh [compare|peers]" >&2; exit 2 ;;
esac
