#!/usr/bin/env bash
set -euo pipefail

PASS=0
WARN=0
FAIL=0

ok()   { printf "  [OK]   %-18s %s\n" "$1" "$2"; PASS=$((PASS + 1)); }
warn() { printf "  [WARN] %-18s %s\n" "$1" "$2"; WARN=$((WARN + 1)); }
fail() { printf "  [MISS] %-18s %s\n" "$1" "$2"; FAIL=$((FAIL + 1)); }

echo "Exaon Core — Linux Environment Check"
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

RV_PREFIX="${CROSS_COMPILE:-}"
if [ -z "$RV_PREFIX" ]; then
    for cand in riscv64-unknown-elf- riscv32-unknown-elf- riscv64-linux-gnu- riscv32-linux-gnu- riscv-none-elf-; do
        if command -v "${cand}gcc" >/dev/null 2>&1; then
            RV_PREFIX="$cand"
            break
        fi
    done
fi

if [ -n "$RV_PREFIX" ] && command -v "${RV_PREFIX}gcc" >/dev/null 2>&1; then
    GCC_VER=$("${RV_PREFIX}gcc" --version | head -n1)
    if echo "" | "${RV_PREFIX}gcc" -march=rv32imac_zicsr_zifencei -mabi=ilp32 -x c -c - -o /dev/null 2>/dev/null; then
        ISA_DETECT="rv32imac_zicsr_zifencei"
    else
        ISA_DETECT="rv32imac"
    fi
    ok "riscv-gcc" "${RV_PREFIX}gcc ($ISA_DETECT) — $GCC_VER"
else
    fail "riscv-gcc" "Install RISC-V GCC (e.g. apt install gcc-riscv64-unknown-elf or gcc-riscv64-linux-gnu)"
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
