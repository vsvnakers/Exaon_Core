FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    build-essential flex bison bc libssl-dev libelf-dev gcc-riscv64-unknown-elf \
    binutils-riscv64-linux-gnu device-tree-compiler xz-utils patch \
    && rm -rf /var/lib/apt/lists/*
