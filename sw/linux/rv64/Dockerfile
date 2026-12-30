FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 AS rootfs
RUN apt-get -o Acquire::Retries=4 update && DEBIAN_FRONTEND=noninteractive \
    apt-get -o Acquire::Retries=4 -o Acquire::http::Pipeline-Depth=0 install -y --no-install-recommends \
    build-essential file cpio unzip rsync wget python3 git gawk xz-utils patch bc libncurses-dev ca-certificates bzip2 perl \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /project
FROM rootfs AS firmware
RUN apt-get -o Acquire::Retries=4 update && DEBIAN_FRONTEND=noninteractive \
    apt-get -o Acquire::Retries=4 -o Acquire::http::Pipeline-Depth=0 install -y --no-install-recommends \
    flex bison libssl-dev libelf-dev gcc-riscv64-unknown-elf binutils-riscv64-linux-gnu device-tree-compiler \
    && rm -rf /var/lib/apt/lists/*
