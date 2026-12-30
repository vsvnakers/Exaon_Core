#!/usr/bin/env bash
# Source from the project root with OUT set to a disposable build directory.
export CVA6_REPO_DIR=$PWD/third_party/cva6 TARGET_CFG=fpga_linux_cv64a6
export HPDCACHE_DIR=$OUT/hpdcache
mkdir -p "$HPDCACHE_DIR"
git -C "$CVA6_REPO_DIR/core/cache_subsystem/hpdcache" archive HEAD | tar -xf - -C "$HPDCACHE_DIR"
(cd "$HPDCACHE_DIR" && patch -p1 < "$CVA6_REPO_DIR/verif/patches/hpdcache-bufferable-attribute.patch")
