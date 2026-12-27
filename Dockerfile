FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive \
    RUSTUP_HOME=/usr/local/rustup \
    CARGO_HOME=/usr/local/cargo \
    PATH=/usr/local/cargo/bin:$PATH

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    ca-certificates \
    curl \
    device-tree-compiler \
    gcc-riscv64-unknown-elf \
    git \
    make \
    python3 \
    python3-pip \
    verilator \
    yosys \
    && rm -rf /var/lib/apt/lists/*

RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | \
    sh -s -- -y --profile minimal --default-toolchain stable --target riscv32imac-unknown-none-elf \
    && pip3 install --break-system-packages --no-cache-dir fusesoc

WORKDIR /workspace
CMD ["/bin/bash"]
