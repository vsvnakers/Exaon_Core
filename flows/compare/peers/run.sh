#!/usr/bin/env bash
# Run after make compare. Check out only the RTL for each peer.
set -euo pipefail
export src="$(cd "$(dirname "$0")" && pwd)"
cd "$src/../../.."
mkdir -p build/peers
cd build/peers
checkout() {
    local dir=${1##*/} rev=$2
    if [[ ! -e $dir ]]; then
        git init -q "$dir"
        git -C "$dir" remote add origin "https://github.com/$1.git"
        git -C "$dir" fetch --depth 1 origin "$rev"
        git -C "$dir" checkout --detach FETCH_HEAD
    fi
    if [[ $(git -C "$dir" rev-parse HEAD) != "$rev" || -n $(git -C "$dir" status --porcelain) ]]; then
        echo "Expected a clean $dir at $rev" >&2
        exit 1
    fi
    bash "$src/build.sh" "$dir" > "$dir.build.log" 2>&1 || { tail -25 "$dir.build.log"; exit 1; }
}
checkout lowRISC/ibex 35c95d7a1324bcb6cd0a89c4276949301e8b4823
checkout openhwgroup/cv32e40p b353438ff469c030c89f6804f3b24a2852880e8b
checkout openhwgroup/cv32e40x d952cd63bc1b4eb58cd893c28ef8283c781e345e
checkout syntacore/scr1 6a4ed70df7f45f639d9b066e44d13eff760357eb
python3 "$src/compare.py"
