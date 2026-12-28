# Auto-detect installed RISC-V toolchain prefix across Linux distributions
ifndef CROSS_COMPILE
CROSS_COMPILE := $(shell \
	for p in riscv64-unknown-elf- riscv32-unknown-elf- riscv-none-elf- riscv64-elf- riscv32-elf- riscv64-linux-gnu- riscv32-linux-gnu-; do \
		if command -v $${p}gcc >/dev/null 2>&1 && command -v $${p}objcopy >/dev/null 2>&1; then echo $$p; break; fi; \
	done)
endif
TOOLCHAIN ?= $(if $(CROSS_COMPILE),gcc,llvm)
ifeq ($(TOOLCHAIN),llvm)
LLVM_BIN ?= $(firstword $(wildcard /opt/homebrew/opt/llvm/bin /usr/local/opt/llvm/bin))
LLVM_PREFIX := $(if $(LLVM_BIN),$(LLVM_BIN)/)
LLD ?= $(shell command -v $(LLVM_PREFIX)ld.lld || command -v ld.lld || { command -v rustc >/dev/null && \
    lld="$$(rustc --print sysroot)/lib/rustlib/$$(rustc -vV | awk '/^host:/ {print $$2}')/bin/gcc-ld/ld.lld"; test -x "$$lld" && echo "$$lld"; })
RVCC := $(LLVM_PREFIX)clang --target=riscv32-unknown-elf $(if $(LLD),--ld-path=$(LLD),-fuse-ld=lld) -Qunused-arguments
OBJCOPY := $(LLVM_PREFIX)llvm-objcopy
else ifeq ($(TOOLCHAIN),gcc)
RV_PREFIX := $(if $(CROSS_COMPILE),$(CROSS_COMPILE),riscv64-unknown-elf-)
RVCC := $(RV_PREFIX)gcc
OBJCOPY := $(RV_PREFIX)objcopy
else
$(error TOOLCHAIN must be gcc or llvm)
endif

ISA_ARCH := $(shell echo '' | $(RVCC) -march=rv32imac_zicsr_zifencei -mabi=ilp32 -x c -c - -o /dev/null 2>/dev/null \
    && echo rv32imac_zicsr_zifencei || echo rv32imac)
