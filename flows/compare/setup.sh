#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
bash flows/compare/deps.sh compare
mkdir -p build/compare
cd build/compare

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
