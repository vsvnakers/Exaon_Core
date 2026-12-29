#!/usr/bin/env bash
# The tarball and all outputs stay in the ignored build tree.
set -euo pipefail
cd "$(dirname "$0")/../../.."
mkdir -p build/os
archive=build/os/linux.tar.xz
if [[ ! -s $archive ]]; then
    curl -fL --retry 3 https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.6.tar.xz -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "d926a06c63dd8ac7df3f86ee1ffc2ce2a3b81a2d168484e76b5b389aba8e56d0  $archive" | shasum -a 256 -c -
docker build -t exaon-kbuild:6.6 sw/linux/demo
docker run --rm -v "$PWD/sw:/project/sw:ro" -v "$PWD/build/os:/project/build/os" \
    -e JOBS="${JOBS:-8}" -e LINUX_SRC=/tmp/linux-6.6 -w /project exaon-kbuild:6.6 \
    bash -ec 'tar -xJf build/os/linux.tar.xz -C /tmp; bash sw/linux/demo/build.sh'
