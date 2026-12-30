#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=build/rv64/test
mkdir -p "$out"
"${VERILATOR:-verilator}" --cc --exe --build -j 4 -Wall --top-module exn_core64 \
    "-GRESET_PC=64'h100000000" --Mdir "$out/obj" -f rtl/rv64/filelist.f "$PWD/tb/exn_core64_tb.cpp"
for isa in rv64im rv64imc; do
    elf="$out/$isa.elf"
    if [[ ${TOOLCHAIN:-llvm} == gcc ]]; then
        cc=("${RV_PREFIX:-riscv64-unknown-elf-}gcc")
        objcopy="${RV_PREFIX:-riscv64-unknown-elf-}objcopy"
    else
        cc=("${LLVM_BIN:-/usr/lib/llvm-18/bin}/clang" --target=riscv64-unknown-elf -fuse-ld=lld)
        objcopy="${LLVM_BIN:-/usr/lib/llvm-18/bin}/llvm-objcopy"
    fi
    "${cc[@]}" -march="$isa" -mabi=lp64 -mcmodel=medany -O2 -ffreestanding -nostdlib -static \
        -Wl,-z,max-page-size=4096,--no-relax,-T,flows/rv64/link.ld flows/rv64/start.S flows/rv64/test.c -o "$elf"
    "$objcopy" -O binary "$elf" "$out/$isa.bin"
    "${QEMU64:-qemu-riscv64}" "$elf" >"$out/$isa.sig"
    echo "$isa"
    "$out/obj/Vexn_core64" "$out/$isa.bin" "$out/$isa.sig"
done
