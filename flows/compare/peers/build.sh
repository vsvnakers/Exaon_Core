#!/bin/bash
set -eu
v=$1
case $v in
cv32e40*)
 export DESIGN_RTL_DIR=$PWD/$v/rtl
 grep -Ev 'bhv.*wrapper|trace|rvfi' $v/${v}_manifest.flist >$v.f
 set -- -f "$v.f"
 if [[ $v == cv32e40x ]]; then set -- -DX "$@"; fi;;
ibex)
 ip=ibex/vendor/lowrisc_ip/ip
 prim=$ip/prim/rtl
 gen=$ip/prim_generic/rtl
 set -- -DIBEX -Iibex/vendor/lowrisc_ip/dv/sv/dv_utils -I$prim -Iibex/rtl -y $prim -y $gen -y ibex/rtl +libext+.sv \
  $prim/prim_util_pkg.sv $prim/prim_cipher_pkg.sv $prim/prim_count_pkg.sv $prim/prim_mubi_pkg.sv $prim/prim_secded_pkg.sv $gen/prim_ram_1p_pkg.sv ibex/rtl/ibex_pkg.sv ibex/rtl/ibex_cheriot_pkg.sv ibex/rtl/ibex_top.sv;;
scr1)
 set -- -DSCR1 -DSCR1_CFG_RV32IMC_MAX -Iscr1/src/includes -F scr1/src/core.files;;
esac
verilator --cc --exe --build -j 3 -DSYNTHESIS -Wno-fatal -Wno-PINMISSING --top-module peer --Mdir obj_$v "$@" "$src/peer.sv" "$src/peer.cpp"
