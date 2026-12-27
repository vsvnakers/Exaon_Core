VERILATOR ?= verilator
YOSYS     ?= yosys
DTC       ?= dtc
CARGO     ?= cargo
BUILD_DIR ?= build
SEEDS     ?= 0 1 7 42
PLATFORM  ?= nangate45
ORFS_DIR  ?=

# Auto-detect installed RISC-V toolchain prefix across Linux distributions
ifndef CROSS_COMPILE
CROSS_COMPILE := $(shell \
	for p in riscv64-unknown-elf- riscv32-unknown-elf- riscv64-linux-gnu- riscv32-linux-gnu- riscv-none-elf-; do \
		if command -v $${p}gcc >/dev/null 2>&1; then echo $$p; break; fi; \
	done)
ifeq ($(CROSS_COMPILE),)
CROSS_COMPILE := riscv64-unknown-elf-
endif
endif

OBJCOPY := $(CROSS_COMPILE)objcopy

.PHONY: all doctor lint test-muldiv test-core sim-linux dtb firmware sim-rustsbi \
        test wave synth openroad-preflight openroad zebu-lint zebu cocotb clean

all: test

doctor:
	@VERILATOR="$(VERILATOR)" YOSYS="$(YOSYS)" CROSS_COMPILE="$(CROSS_COMPILE)" bash scripts/check_env.sh

lint:
	$(MAKE) -C flows/verilator lint VERILATOR=$(VERILATOR)
	$(MAKE) -C flows/zebu lint VERILATOR=$(VERILATOR)

test-muldiv:
	$(MAKE) -C flows/verilator sim-muldiv VERILATOR=$(VERILATOR)

test-core:
	$(MAKE) -C flows/verilator sim-core \
		VERILATOR=$(VERILATOR) CROSS_COMPILE=$(CROSS_COMPILE) SEEDS="$(SEEDS)"

sim-linux:
	$(MAKE) -C flows/verilator sim-linux \
		VERILATOR=$(VERILATOR) CROSS_COMPILE=$(CROSS_COMPILE)

dtb: $(BUILD_DIR)/sw/exaon.dtb

$(BUILD_DIR)/sw/exaon.dtb: sw/dts/exaon.dts
	@mkdir -p $(BUILD_DIR)/sw
	$(DTC) -I dts -O dtb -o $@ $<

firmware: $(BUILD_DIR)/sw/rustsbi-exaon.bin

$(BUILD_DIR)/sw/rustsbi-exaon.bin: sw/rustsbi-exaon/Cargo.toml sw/rustsbi-exaon/link.ld sw/rustsbi-exaon/src/main.rs
	@mkdir -p $(BUILD_DIR)/sw
	(cd sw/rustsbi-exaon && $(CARGO) build --release)
	$(OBJCOPY) -O binary \
		sw/rustsbi-exaon/target/riscv32imac-unknown-none-elf/release/rustsbi-exaon $@

sim-rustsbi: sim-linux dtb firmware
	$(BUILD_DIR)/verilator/linux/Vexn_axi4_top \
		--bios $(BUILD_DIR)/sw/rustsbi-exaon.bin \
		--dtb $(BUILD_DIR)/sw/exaon.dtb \
		--expect "Platform: Exaon Core Sv32" \
		--max-cycles 200000

test: lint test-muldiv test-core sim-linux

wave:
	$(MAKE) -C flows/verilator wave \
		VERILATOR=$(VERILATOR) CROSS_COMPILE=$(CROSS_COMPILE)

synth:
	$(MAKE) -C flows/yosys synth YOSYS=$(YOSYS)

openroad-preflight:
	$(MAKE) -C flows/openroad preflight YOSYS=$(YOSYS) PLATFORM=$(PLATFORM)

openroad:
	$(MAKE) -C flows/openroad flow ORFS_DIR=$(ORFS_DIR) PLATFORM=$(PLATFORM)

zebu-lint:
	$(MAKE) -C flows/zebu lint VERILATOR=$(VERILATOR)

zebu:
	$(MAKE) -C flows/zebu compile

cocotb:
	$(MAKE) -C flows/cocotb

clean:
	rm -rf $(BUILD_DIR) flows/cocotb/results.xml flows/cocotb/__pycache__
