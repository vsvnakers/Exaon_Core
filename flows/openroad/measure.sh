#!/usr/bin/env bash
# Run the selected benchmark configuration through CTS in a pinned Linux container.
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
    cv64) top=cv; define=; abc_options="-script +strash;map" ;;
    rv64) top=exn_axi64; define=; abc_options="-script +strash;map" ;;
    video) top=exn_video; define=-DEXN_VIDEO_FAKERAM ;;
    ic-sram|l1-sram) define=; abc_options="-script +strash;map" ;;
    zb) define=-DEXN_ZBA_ZBB ;;
    *) echo "Usage: bash flows/openroad/measure.sh [zb|video|rv64|cv64|ic-sram|l1-sram]" >&2; exit 2 ;;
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
else
    test -s "$rtl/filelist.f"
fi
period=${CLOCK_NS:-5.0}
[[ $period =~ ^[0-9]+([.][0-9]+)?$ && $period =~ [1-9] ]] || exit 2
mkdir -p "$(dirname "$out")"
# A new directory keeps a failed stage from picking up a stale checkpoint.
mkdir "$out"
cp -R "$rtl" "$out/rtl"
cp "$src/measure.tcl" "$out/"
echo "Reports: $out"
# Keep the asynchronous rst_n exception on RV32 and CVA6. Exaon RV64 has synchronous rst.
sed "s/set clk_period .*/set clk_period $period/" "$src/constraint.sdc" |
    awk -v top="$top" 'top != "exn_axi64" || !/^set_false_path/' > "$out/constraint.sdc"
config="L1_BITS=$bits"
lib=/OpenROAD-flow-scripts/flow/platforms/nangate45/lib/NangateOpenCellLibrary_typical.lib
if [[ $top == cv ]]; then
    config=L1_BYTES=8192
    # Reuse the simulation wrapper. Replace only the three 1RW HPDcache
    # primitives in the temporary copy, retaining bit and byte write enables.
    OUT=$(cd "$out" && pwd)
    source flows/rv64/perf/cva6.sh
    cp -R "$CVA6_REPO_DIR" "$out/cva6"
    cp flows/compare/cv.sv "$src/macro_bank.sv" "$out/"
    python3 flows/rv64/perf/cv_map.py
    touch "$out/cv64"
    echo 24 >"$out/macros"
    cat > "$out/map.ys" <<YS
read_liberty -lib ${lib%/*}/fakeram45_256x32.lib
plugin -i slang
read_slang --top cv -GDATA_WIDTH=64 -GL1_BYTES=8192 -DSYNTHESIS --ignore-assertions -f cv.f macro_bank.sv cv.sv
YS
elif [[ $top == exn_axi64 ]]; then
    touch "$out/rv64"
    if grep -q exn_l1_64 "$out/rtl/rv64/filelist.f"; then
        default=10
        if grep -q 'L1_BITS=11' "$out/rtl/rv64/exn_axi64.v"; then default=11; fi
        index=${RV64_L1_BITS:-$default}
        case "$index" in 9|10|11) ;; *) echo "RV64_L1_BITS must be 9, 10 or 11" >&2; exit 2 ;; esac
        config=L1_BYTES=$((8 << index))
        if grep -q 'localparam SET_BITS' "$out/rtl/rv64/exn_l1_64.v"; then
            # Two caches x two ways x two words each. Each tag bank
            # fits a single macro even at 16 KiB per cache.
            echo $((8 + (8 << (index - 9)))) > "$out/macros"
        else
            echo $((8 << (index - 8))) > "$out/macros"
        fi
        cp "$src/rv64_bank.v" "$out/rtl/cache/exn_sram_bank.v"
        cp "$src/macro_bank.sv" "$out/"
        macro="-sv macro_bank.sv"
    else
        config=UNIFIED_BYTES=4096
        echo 7 > "$out/ic-sram"
        touch "$out/dc-sram"
        cp "$src/icache_bank.v" "$out/rtl/cache/exn_sram_bank.v"
        macro=
    fi
    cat > "$out/map.ys" <<YS
read_liberty -lib ${lib%/*}/fakeram45_256x32.lib
read_verilog $macro $(xargs <"$out/rtl/rv64/filelist.f")
YS
    if [[ ${RV64_LOAD_BYPASS:-0} == 1 ]]; then
        echo "chparam -set LOAD_BYPASS 1 $top" >> "$out/map.ys"
        config+=" LOAD_BYPASS=1"
    fi
    if [[ -n $macro && ${index:-10} != ${default:-10} ]]; then
        echo "chparam -set L1_BITS $index $top" >> "$out/map.ys"
    fi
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
echo "$image $define $config TOP=$top CLOCK_NS=$period" >"$out/config.txt"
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
