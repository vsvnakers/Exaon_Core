#!/bin/bash
set -eu
v=$1
rtl=../../third_party/$v
case $v in
cv32e40*)
 export DESIGN_RTL_DIR=$PWD/$rtl/rtl
 grep -Ev 'bhv.*wrapper|trace|rvfi' "$rtl/${v}_manifest.flist" >$v.f
 set -- -f "$v.f"
 if [[ $v == cv32e40x ]]; then set -- -DX "$@"; fi;;
ibex)
 ip=$rtl/vendor/lowrisc_ip/ip
 prim=$ip/prim/rtl
 gen=$ip/prim_generic/rtl
 set -- -DIBEX -I$rtl/vendor/lowrisc_ip/dv/sv/dv_utils -I$prim -I$rtl/rtl -y $prim -y $gen -y $rtl/rtl +libext+.sv \
  $prim/prim_util_pkg.sv $prim/prim_cipher_pkg.sv $prim/prim_count_pkg.sv $prim/prim_mubi_pkg.sv $prim/prim_secded_pkg.sv $gen/prim_ram_1p_pkg.sv $rtl/rtl/ibex_pkg.sv $rtl/rtl/ibex_cheriot_pkg.sv $rtl/rtl/ibex_top.sv;;
scr1)
 set -- -DSCR1 -DSCR1_CFG_RV32IMC_MAX -I$rtl/src/includes -F $rtl/src/core.files;;
esac
verilator --cc --exe --build -j 3 -DSYNTHESIS -Wno-fatal -Wno-PINMISSING --top-module peer --Mdir obj_$v "$@" "$src/peer.sv" "$src/peer.cpp"
