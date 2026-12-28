#!/usr/bin/env bash
# Run the 4 KiB benchmark configuration through CTS in a pinned Linux container.
set -euo pipefail
cd "$(dirname "$0")/../.."
src=$PWD/flows/openroad
rtl=${RTL_DIR:-$PWD/rtl}
out=${PPA_DIR:-$PWD/build/openroad/$(date +%Y%m%d-%H%M%S)}
image=openroad/orfs@sha256:4910de467a12326a2d78e0d8b8960fd75ffe5515f94bb51903cbeabf6c30da1b
case ${1:-} in
    "") define= ;;
    zb) define=-DEXN_ZBA_ZBB ;;
    *) echo "Usage: bash flows/openroad/measure.sh [zb]" >&2; exit 2 ;;
esac
test -s "$rtl/filelist.f"
mkdir -p "$(dirname "$out")"
# A new directory keeps a failed stage from picking up a stale checkpoint.
mkdir "$out"
cp -R "$rtl" "$out/rtl"
cp "$src"/{constraint.sdc,measure.tcl} "$out/"
echo "Reports: $out"
echo "$image $define" >"$out/config.txt"
lib=/OpenROAD-flow-scripts/flow/platforms/nangate45/lib/NangateOpenCellLibrary_typical.lib
cat > "$out/map.ys" <<YS
read_verilog $define $(xargs <"$out/rtl/filelist.f")
chparam -set ICACHE_INDEX_BITS 7 -set DCACHE_INDEX_BITS 7 -set ICACHE_BURST_ENABLE 1 exn_axi4_top
hierarchy -check -top exn_axi4_top
synth -top exn_axi4_top -flatten -noabc
check -assert
dfflibmap -liberty $lib
abc -liberty $lib -D 5000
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
