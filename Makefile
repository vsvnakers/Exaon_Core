VERILATOR     ?= verilator
YOSYS         ?= yosys
CROSS_COMPILE ?= riscv64-unknown-elf-
BUILD_DIR     ?= build
SEEDS         ?= 0 1 7 42
PLATFORM      ?= nangate45
ORFS_DIR      ?=

.PHONY: all lint test-muldiv test-core sim-linux test wave synth \
        openroad-preflight openroad zebu-lint zebu cocotb clean

all: test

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
