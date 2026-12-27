#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -eq 0 ]; then exec make -C "$(dirname "$0")/.." doctor; fi

PASS=0
WARN=0
FAIL=0

ok()   { printf "  [OK]   %-18s %s\n" "$1" "$2"; PASS=$((PASS + 1)); }
warn() { printf "  [WARN] %-18s %s\n" "$1" "$2"; WARN=$((WARN + 1)); }
fail() { printf "  [MISS] %-18s %s\n" "$1" "$2"; FAIL=$((FAIL + 1)); }

echo "Exaon Core — Simulation Environment Check"
echo "===================================="

if command -v "${VERILATOR:-verilator}" >/dev/null 2>&1; then
    VER_STR=$("${VERILATOR:-verilator}" --version | head -n1)
    ok "verilator" "$VER_STR"
else
    fail "verilator" "Install Verilator >= 5.0 (e.g. apt install verilator)"
fi

if command -v g++ >/dev/null 2>&1; then
    ok "g++" "$(g++ --version | head -n1)"
else
    fail "g++" "Install C++17 compiler (e.g. apt install build-essential)"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if printf '.globl _start\n_start: fence.i\n' | "$@" -march="$ISA_ARCH" -mabi=ilp32 \
        -nostdlib -static -no-pie -x assembler - -o "$tmp/test.elf" &&
        "$OBJCOPY" -O binary "$tmp/test.elf" "$tmp/test.bin" && test -s "$tmp/test.bin"; then
    ok "riscv" "$("$@" --version | head -n1) ($ISA_ARCH, $OBJCOPY)"
else
    fail "riscv" "Check RISC-V GCC/binutils or LLVM clang, ld.lld and llvm-objcopy"
fi
if command -v python3 >/dev/null; then
    ok "python3" "$(python3 --version)"
else
    fail "python3" "Install Python 3 for program conversion and benchmarks"
fi

if command -v "${YOSYS:-yosys}" >/dev/null 2>&1; then
    ok "yosys" "$("${YOSYS:-yosys}" -V | head -n1)"
else
    warn "yosys" "Optional for simulation, required for 'make synth' / 'make openroad-preflight'"
fi

if command -v dtc >/dev/null 2>&1; then
    ok "dtc" "$(dtc --version | head -n1)"
else
    warn "dtc" "Optional, required for 'make dtb' (apt install device-tree-compiler)"
fi

if command -v cargo >/dev/null 2>&1 && command -v rustup >/dev/null 2>&1; then
    if rustup target list --installed | grep -qx "riscv32imac-unknown-none-elf"; then
        ok "rust (rustsbi)" "$(rustc --version) [riscv32imac-unknown-none-elf]"
    else
        warn "rust (rustsbi)" "Run: rustup target add riscv32imac-unknown-none-elf"
    fi
else
    warn "rust (rustsbi)" "Optional, required for 'make firmware' / 'make sim-rustsbi'"
fi

if command -v fusesoc >/dev/null 2>&1; then
    ok "fusesoc" "$(fusesoc --version 2>/dev/null | head -n1)"
else
    warn "fusesoc" "Optional, install via: pip install fusesoc"
fi

echo "------------------------------------"
echo "Summary: ${PASS} OK, ${WARN} optional warnings, ${FAIL} required missing"
if [ "$FAIL" -gt 0 ]; then
    echo "Tip: On Ubuntu/Debian 24.04 run:"
    echo "  sudo apt-get install -y build-essential verilator yosys gcc-riscv64-unknown-elf device-tree-compiler"
    echo "Or use the pinned container: docker build -t exaon-dev ."
    exit 1
fi
