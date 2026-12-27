#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build/compare
cd build/compare

checkout() {
    local dir=${1##*/} rev=$2
    if [[ ! -e $dir ]]; then
        git init -q "$dir"
        git -C "$dir" remote add origin "https://github.com/$1.git"
        git -C "$dir" fetch --depth 1 origin "$rev"
        git -C "$dir" checkout --detach FETCH_HEAD
    fi
    if [[ $(git -C "$dir" rev-parse HEAD) != "$rev" ]]; then
        echo "Expected $dir at $rev. Preserve local changes and move the existing directory aside." >&2
        exit 1
    fi
}
checkout openhwgroup/cva6 bc70d82da186048a64b95060fb22f388895a2909
checkout eembc/coremark 96a71e474305e2ba177bcc5427a46f5429582bc8
checkout embench/embench-iot 09c2ed8c3b7008c95d08b038de4a3f6dc103ed70
git -C cva6 submodule update --init --depth 1 core/cache_subsystem/hpdcache core/cvfpu
git -C cva6/core/cvfpu submodule update --init --depth 1 src/fpu_div_sqrt_mvp
patch=$PWD/cva6/verif/patches/hpdcache-bufferable-attribute.patch
hp=cva6/core/cache_subsystem/hpdcache
if ! git -C "$hp" apply --reverse --check "$patch" 2>/dev/null; then
    git -C "$hp" apply "$patch"
fi

if [[ -z ${RV_PREFIX:-} ]]; then
    pkg=xpack-riscv-none-elf-gcc-15.2.0-1
    archive=$pkg-darwin-arm64.tar.gz
    if [[ $(uname -sm) != "Darwin arm64" ]]; then
        echo "Set RV_PREFIX to an RV32IMC multilib GCC prefix with newlib, including trailing dash." >&2
        exit 1
    fi
    if [[ ! -x $pkg/bin/riscv-none-elf-gcc ]]; then
        curl -fLsS --retry 3 -o "$archive" \
          "https://github.com/xpack-dev-tools/riscv-none-elf-gcc-xpack/releases/download/v15.2.0-1/$archive"
        echo "6588e8351455fad8aca37551f0e5a5543f3346bfa9a837cf03cbd3bdd4989f8f  $archive" | shasum -a 256 -c -
        tar xf "$archive"
    fi
fi
