#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=$PWD/build/rv64/os
mkdir -p "$out" build/os
while read -r sha name url; do
    path=$out/$name
    if [[ $name == linux.tar.xz ]]; then path=$PWD/build/os/$name; fi
    if [[ ! -f $path ]]; then
        curl -fL --retry 4 -o "$path.part" "$url"
        echo "$sha  $path.part" | shasum -a 256 -c -
        mv "$path.part" "$path"
    else
        echo "$sha  $path" | shasum -a 256 -c -
    fi
done <sw/linux/rv64/sources.txt

if [[ -z ${RV64_ROOT_IMAGE:-} ]]; then
    RV64_ROOT_IMAGE=exaon64-rootfs:dev
    docker build --platform linux/amd64 --target rootfs -t "$RV64_ROOT_IMAGE" - <sw/linux/rv64/Dockerfile
fi
if [[ -z ${RV64_BUILD_IMAGE:-} ]]; then
    RV64_BUILD_IMAGE=exaon64-firmware:dev
    docker build --target firmware -t "$RV64_BUILD_IMAGE" - <sw/linux/rv64/Dockerfile
fi
run=(docker run --rm --network=none -w /project -v "$PWD/sw:/project/sw:ro"
     -v "$PWD/build/os/linux.tar.xz:/project/build/os/linux.tar.xz:ro"
     -v "$out:/project/build/rv64/os")
"${run[@]}" "$RV64_BUILD_IMAGE" bash sw/linux/rv64/compile-init.sh
"${run[@]}" --platform linux/amd64 "$RV64_ROOT_IMAGE" bash sw/linux/rv64/target.sh
"${run[@]}" "$RV64_BUILD_IMAGE" bash sw/linux/rv64/build.sh
