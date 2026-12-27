VERILATOR ?= verilator
YOSYS     ?= yosys
DTC       ?= dtc
CARGO     ?= cargo
BUILD_DIR ?= build
SEEDS     ?= 0 1 7 42
PLATFORM  ?= nangate45
ORFS_DIR  ?=

include scripts/riscv.mk

.PHONY: all doctor lint test-muldiv test-core sim-linux dtb firmware sim-rustsbi \
        test wave synth openroad-preflight openroad zebu-lint zebu cocotb clean

all: test

doctor:
	@VERILATOR="$(VERILATOR)" YOSYS="$(YOSYS)" OBJCOPY="$(OBJCOPY)" ISA_ARCH="$(ISA_ARCH)" bash scripts/check_env.sh $(RVCC)

lint:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" lint VERILATOR=$(VERILATOR)
	$(MAKE) -C flows/zebu lint VERILATOR=$(VERILATOR)

test-muldiv:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" sim-muldiv VERILATOR=$(VERILATOR)

test-core:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" sim-core \
		VERILATOR=$(VERILATOR) SEEDS="$(SEEDS)"

sim-linux:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" sim-linux \
		VERILATOR=$(VERILATOR)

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

.PHONY: bench
DCACHE_BITS ?= 4 5 6 7 8
bench:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" bench DCACHE_BITS="$(DCACHE_BITS)" SEEDS="$(SEEDS)"

test: lint test-muldiv test-core sim-linux

wave:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" wave \
		VERILATOR=$(VERILATOR)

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

.PHONY: compare compare-setup compare-rtl compare-programs
compare-setup:
	bash flows/compare/setup.sh

compare-rtl: compare-setup
	bash flows/compare/rtl.sh

compare-programs: compare-setup
	bash flows/compare/programs.sh

compare: compare-rtl compare-programs
	python3 flows/compare/run.py

.PHONY: pairing
pairing: compare-programs
	bash flows/pairing/rtl.sh
	python3 flows/pairing/run.py
