FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09
RUN apt-get -o Acquire::Retries=4 update && \
    DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=4 install -y --no-install-recommends \
    build-essential python3 clang-18 llvm-18 lld-18 verilator iverilog yosys qemu-user && \
    rm -rf /var/lib/apt/lists/*
ENV TOOLCHAIN=llvm LLVM_BIN=/usr/lib/llvm-18/bin NPROC=4
WORKDIR /exaon
COPY Makefile ./
COPY rtl rtl
COPY scripts scripts
COPY flows flows
COPY tb tb
COPY sw/linux/rv64/polynomial.c sw/linux/rv64/
CMD ["make","test-int8","test-zve","NPROC=4"]
