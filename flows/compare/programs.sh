#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../.."
src=$PWD/flows/compare
link=$PWD/tb/programs/link.ld
cd build/compare
mkdir -p images
prefix=${RV_PREFIX:-$PWD/xpack-riscv-none-elf-gcc-15.2.0-1/bin/riscv-none-elf-}
build() {
    local name=$1
    shift
    "${prefix}gcc" -std=gnu11 -O2 -march=rv32imc -mabi=ilp32 -mstrict-align -nostartfiles \
      -fno-strict-aliasing -ffunction-sections -fdata-sections -Wl,--gc-sections,--no-relax \
      -T "$link" "$src/start.S" "$src/port.c" "$@" -lm -lc -lgcc -o "images/$name.elf"
    "${prefix}objcopy" -O binary "images/$name.elf" "images/$name.bin"
}
build coremark -DCOREMARK '-DFLAGS_STR="-O2 -march=rv32imc"' -DITERATIONS=3 -DHAS_FLOAT=0 -DHAS_TIME_H=0 -DUSE_CLOCK=0 \
    -Icoremark -Icoremark/barebones coremark/core_{main,list_join,matrix,state,util}.c
support=embench-iot/support
for dir in embench-iot/src/*; do
    build "${dir##*/}" -DGLOBAL_SCALE_FACTOR=1 -DWARMUP_HEAT=1 -I"$support" \
        "$support/main.c" "$support/beebsc.c" "$dir"/*.c
done
