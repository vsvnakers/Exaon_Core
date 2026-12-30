#!/usr/bin/env bash
# Run the 4 or 8 KiB benchmark configuration through CTS in a pinned Linux container.
set -euo pipefail
cd "$(dirname "$0")/../.."
src=$PWD/flows/openroad
rtl=${RTL_DIR:-$PWD/rtl}
out=${PPA_DIR:-$PWD/build/openroad/$(date +%Y%m%d-%H%M%S)}
image=openroad/orfs@sha256:4910de467a12326a2d78e0d8b8960fd75ffe5515f94bb51903cbeabf6c30da1b
top=exn_axi4_top
abc_options=
case ${1:-} in
    "") define= ;;
    rv64) top=exn_axi64; define=; abc_options="-script +strash;map" ;;
    video) top=exn_video; define=-DEXN_VIDEO_FAKERAM ;;
    ic-sram|l1-sram) define=; abc_options="-script +strash;map" ;;
    zb) define=-DEXN_ZBA_ZBB ;;
    *) echo "Usage: bash flows/openroad/measure.sh [zb|video|rv64|ic-sram|l1-sram]" >&2; exit 2 ;;
esac
if [[ ${VECTOR:-0} == 1 ]]; then
    [[ ${1:-} == l1-sram ]] || { echo "VECTOR=1 requires l1-sram" >&2; exit 2; }
    define=-DEXN_VECTOR
    if [[ ${DP4A:-0} == 1 ]]; then define+=" -DEXN_DP4A"; fi
fi
bits=${L1_BITS:-7}
case "$bits" in 7|8) ;; *) exit 2 ;; esac
if [[ $top == exn_axi64 ]]; then
    test -s "$rtl/rv64/filelist.f"
    default_period=10.0
else
    test -s "$rtl/filelist.f"
    default_period=5.0
fi
period=${CLOCK_NS:-$default_period}
[[ $period =~ ^[0-9]+([.][0-9]+)?$ && $period =~ [1-9] ]] || exit 2
mkdir -p "$(dirname "$out")"
# A new directory keeps a failed stage from picking up a stale checkpoint.
mkdir "$out"
cp -R "$rtl" "$out/rtl"
cp "$src/measure.tcl" "$out/"
echo "Reports: $out"
# Only rst_n on RV32 has a false path. RV64 rst is synchronous.
sed "s/set clk_period .*/set clk_period $period/" "$src/constraint.sdc" |
    awk -v top="$top" 'top != "exn_axi64" || !/^set_false_path/' > "$out/constraint.sdc"
echo "$image $define L1_BITS=$bits TOP=$top CLOCK_NS=$period" >"$out/config.txt"
lib=/OpenROAD-flow-scripts/flow/platforms/nangate45/lib/NangateOpenCellLibrary_typical.lib
if [[ $top == exn_axi64 ]]; then
    # Four 512x32 logical banks, two macros per bank.
    echo 7 > "$out/ic-sram"
    touch "$out/dc-sram" "$out/rv64"
    cp "$src/icache_bank.v" "$out/rtl/cache/exn_sram_bank.v"
    cat > "$out/map.ys" <<YS
read_liberty -lib ${lib%/*}/fakeram45_256x32.lib
read_verilog $(xargs <"$out/rtl/rv64/filelist.f")
YS
elif [[ $top == exn_video ]]; then
    touch "$out/video"
    cat > "$out/map.ys" <<YS
read_liberty -lib ${lib%/*}/fakeram45_1024x32.lib
read_verilog -sv $define rtl/soc/exn_video.sv
YS
else
    : > "$out/map.ys"
    if [[ ${1:-} == ic-sram || ${1:-} == l1-sram ]]; then
        if [[ $1 == l1-sram ]]; then
            test -s "$out/rtl/cache/exn_data_bank.v"
            cp "$src/dcache_bank.v" "$out/rtl/cache/exn_data_bank.v"
            touch "$out/dc-sram"
        fi
        echo "$bits" > "$out/ic-sram"
        cp "$src/icache_bank.v" "$out/rtl/cache/exn_sram_bank.v"
        echo "read_liberty -lib ${lib%/*}/fakeram45_256x32.lib" >> "$out/map.ys"
    fi
    cat >> "$out/map.ys" <<YS
read_verilog $define $(xargs <"$out/rtl/filelist.f")
chparam -set ICACHE_INDEX_BITS $bits -set DCACHE_INDEX_BITS $bits -set ICACHE_BURST_ENABLE 1 exn_axi4_top
YS
fi
cat >> "$out/map.ys" <<YS
hierarchy -check -top $top
synth -top $top -flatten -noabc
check -assert
dfflibmap -liberty $lib
abc $abc_options -liberty $lib -D 5000
clean
setundef -zero
splitnets
opt_clean
hilomap -hicell LOGIC1_X1 Z -locell LOGIC0_X1 Z
tee -o area.rpt stat -liberty $lib
write_verilog -noattr -noexpr -nohex -nodec mapped.v
YS
run_stage() {
    local stage=$1
    shift
    echo "Running $stage"
    docker run --rm --platform linux/amd64 --ulimit core=0 \
        -e KMP_AFFINITY=disabled -e KMP_TOPOLOGY_METHOD=flat -e STAGE="$stage" \
        -v "$(cd "$out" && pwd):/work" -w /work --entrypoint "$1" "$image" "${@:2}" \
        >"$out/$stage.log" 2>&1 || { tail -30 "$out/$stage.log"; return 1; }
}
tools=/OpenROAD-flow-scripts/tools/install
run_stage synth "$tools/yosys/bin/yosys" -s map.ys
run_stage floorplan "$tools/OpenROAD/bin/openroad" -threads 4 -no_init -exit measure.tcl
run_stage physical "$tools/OpenROAD/bin/openroad" -threads 5 -no_init -exit measure.tcl
test -s "$out/cts.odb"
grep 'Chip area' "$out/area.rpt"
grep -A5 '^STAGE cts' "$out/physical.log"
