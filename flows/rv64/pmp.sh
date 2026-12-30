#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=build/rv64/pmp
mkdir -p "$out"
run_checks() {
    iverilog -g2012 -s exn_pmp64_tb -o "$out/pmp" "$1" tb/exn_pmp64_tb.sv
    vvp "$out/pmp"
}
run_checks rtl/rv64/exn_pmp64.v
if command -v "${YOSYS:-yosys}" >/dev/null; then
    "${YOSYS:-yosys}" -q -p "read_verilog rtl/rv64/exn_pmp64.v; synth -top exn_pmp64 -noabc; check -assert; write_verilog -noattr $out/netlist.v"
    run_checks "$out/netlist.v"
fi
