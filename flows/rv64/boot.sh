#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
images=${RV64_IMAGES:-build/rv64/os}
obj=build/rv64/os/obj
args=(-Wall)
if [[ ${RV64_GC:-0} == 1 ]]; then
    obj=build/rv64/os-gc/obj
    images=${RV64_IMAGES:-build/rv64/os-gc}
    args=(-Wno-fatal -DSYNTHESIS -f rtl/rv64/fd.f -CFLAGS -DEXN_LP64D)
fi
if [[ ${RV64_BYPASS:-0} == 1 ]]; then
    obj+=-bypass
    args+=("-GLOAD_BYPASS=1'b1")
fi
for f in fw_jump.bin Image board.dtb; do
    [[ -s "$images/$f" ]] || { echo "Missing $images/$f. Run make linux64-image." >&2; exit 2; }
done
mkdir -p "$obj"
"${VERILATOR:-verilator}" --cc --exe --build -j 6 "${args[@]}" --top-module exn_soc64 \
    -f rtl/rv64/filelist.f -f rtl/rv64/soc.f --Mdir "$obj" "$PWD/tb/exn_linux64.cpp"
exec "$obj/Vexn_soc64" "$images/fw_jump.bin" "$images/Image" "$images/board.dtb"
