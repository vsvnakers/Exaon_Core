#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../.."
src=$PWD/flows/compare
link=$PWD/tb/programs/link.ld
cd build/compare
profile=${1:-}
abi=ilp32
extra=()
case "$profile" in
    "")    arch=rv32imc; images=images ;;
    rv64|rv64-b|rv64-xs)
           arch=rv64imc; images=images-$profile; abi=lp64
           if [[ $profile == rv64-b ]]; then arch+=_zba_zbb_zbs; fi
           # The upstream bare-metal port assumes pointers fit in ee_u32.
           extra=(-mcmodel=medany -I"$images")
           if [[ $profile == rv64-xs ]]; then extra+=(-DX1_UART); fi
           mkdir -p "$images"
           sed 's/typedef ee_u32 *ee_ptr_int;/typedef uintptr_t ee_ptr_int;/' \
             ../../third_party/coremark/barebones/core_portme.h >"$images/core_portme.h" ;;
    zb)    arch=rv32imc_zba_zbb; images=images-zb ;;
    gcc-tuned|clang-base|clang-tuned) arch=rv32imc; images=images-$profile ;;
    *)     echo "Usage: bash flows/compare/programs.sh [rv64|rv64-b|rv64-xs|zb|gcc-tuned|clang-base|clang-tuned]" >&2; exit 2 ;;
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
    local common=(-std=gnu11 -O2 -march="$arch" -mabi="$abi" ${extra[@]+"${extra[@]}"} -mstrict-align
                  -fno-strict-aliasing -ffunction-sections -fdata-sections)
    local linkargs=(-nostartfiles -Wl,--gc-sections,--no-relax -T "$link" "$src/start.S")
    if [[ $profile == "" || $abi == lp64 || $profile == zb ]]; then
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
