#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../.."
src=$PWD/flows/compare
link=$PWD/tb/programs/link.ld
cd build/compare
profile=${1:-}
case "$profile" in
    "")    arch=rv32imc; images=images ;;
    zb)    arch=rv32imc_zba_zbb; images=images-zb ;;
    gcc-tuned|clang-base|clang-tuned) arch=rv32imc; images=images-$profile ;;
    *)     echo "Usage: bash flows/compare/programs.sh [zb|gcc-tuned|clang-base|clang-tuned]" >&2; exit 2 ;;
esac
mkdir -p "$images"
prefix=${RV_PREFIX:-$PWD/xpack-riscv-none-elf-gcc-15.2.0-1/bin/riscv-none-elf-}
# Keep all scheduling experiments separate from the paired GCC reference.
if [[ $profile == clang-* ]]; then
    clang=${RV_CLANG:-clang}
    sysroot=$("${prefix}gcc" -print-sysroot)
    test -n "$sysroot" || { echo "Clang needs the GCC newlib sysroot" >&2; exit 1; }
fi
build() {
    local name=$1
    shift
    local gcc=${prefix}gcc
    local common=(-std=gnu11 -O2 -march="$arch" -mabi=ilp32 -mstrict-align
                  -fno-strict-aliasing -ffunction-sections -fdata-sections)
    local linkargs=(-nostartfiles -Wl,--gc-sections,--no-relax -T "$link" "$src/start.S")
    if [[ $profile == "" || $profile == zb ]]; then
        "$gcc" "${common[@]}" "${linkargs[@]}" "$src/port.c" "$@" -lm -lc -lgcc -o "$images/$name.elf"
    else
        # Freeze the GCC counter hooks. Clang otherwise emits an extra
        # instruction between minstret and mcycle and moves the timing window.
        local cc=("$gcc") flags=() sources=() linked=() arg obj
        if [[ $profile == clang-* ]]; then
            cc=("$clang" --target=riscv32-unknown-elf --sysroot="$sysroot" -isystem "$sysroot/include")
        fi
        if [[ $profile == *-tuned ]]; then cc+=(-mtune=sifive-7-series); fi
        for arg in "$@"; do
            if [[ $arg == *.c ]]; then sources+=("$arg"); else flags+=("$arg"); fi
        done
        "$gcc" "${common[@]}" "${flags[@]}" -c "$src/port.c" -o "$images/$name-port.o"
        for arg in "${sources[@]}"; do
            obj=$images/$name-${#linked[@]}.o
            "${cc[@]}" "${common[@]}" "${flags[@]}" -c "$arg" -o "$obj"
            linked+=("$obj")
        done
        "$gcc" "${common[@]}" "${linkargs[@]}" "$images/$name-port.o" "${linked[@]}" \
            -lm -lc -lgcc -o "$images/$name.elf"
    fi
    "${prefix}objcopy" -O binary "$images/$name.elf" "$images/$name.bin"
}
build coremark -DCOREMARK "-DFLAGS_STR=\"-O2 -march=$arch\"" -DITERATIONS=3 -DHAS_FLOAT=0 -DHAS_TIME_H=0 -DUSE_CLOCK=0 \
    -I../../third_party/coremark -I../../third_party/coremark/barebones ../../third_party/coremark/core_{main,list_join,matrix,state,util}.c
support=../../third_party/embench-iot/support
for dir in ../../third_party/embench-iot/src/*; do
    build "${dir##*/}" -DGLOBAL_SCALE_FACTOR=1 -DWARMUP_HEAT=1 -I"$support" \
        "$support/main.c" "$support/beebsc.c" "$dir"/*.c
done
