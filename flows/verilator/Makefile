ROOT          := $(abspath ../..)
VERILATOR     ?= verilator
CROSS_COMPILE ?= riscv64-unknown-elf-
BUILD_DIR     ?= $(ROOT)/build/verilator
TRACE         ?= 0
SEEDS         ?= 0 1 7 42

CC      := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
RTL     := $(addprefix $(ROOT)/,$(shell cat $(ROOT)/rtl/filelist.f))

ASFLAGS := -march=rv32im_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles \
           -Wl,-T,$(ROOT)/tb/programs/link.ld

PROGS   := smoke_rv32im exceptions
HEXES   := $(addprefix $(BUILD_DIR)/programs/,$(addsuffix .hex,$(PROGS)))

VFLAGS_COMMON := --cc --exe --build -j 0
ifeq ($(TRACE),1)
CORE_DIR    := $(BUILD_DIR)/core_trace
VFLAGS_CORE := $(VFLAGS_COMMON) --trace
else
CORE_DIR    := $(BUILD_DIR)/core
VFLAGS_CORE := $(VFLAGS_COMMON)
endif

.PHONY: all lint sim-muldiv sim-core wave clean

all: lint sim-muldiv sim-core

lint:
	cd $(ROOT) && $(VERILATOR) --lint-only -Wall --top-module exn_axi4_top -f rtl/filelist.f

$(BUILD_DIR)/muldiv/Vexn_muldiv: $(ROOT)/rtl/core/exn_muldiv.v $(ROOT)/tb/exn_muldiv_tb.cpp
	@mkdir -p $(BUILD_DIR)/muldiv
	$(VERILATOR) $(VFLAGS_COMMON) --top-module exn_muldiv \
		--Mdir $(BUILD_DIR)/muldiv \
		$(ROOT)/rtl/core/exn_muldiv.v $(ROOT)/tb/exn_muldiv_tb.cpp

sim-muldiv: $(BUILD_DIR)/muldiv/Vexn_muldiv
	$<

$(BUILD_DIR)/programs/%.elf: $(ROOT)/tb/programs/%.S $(ROOT)/tb/programs/link.ld
	@mkdir -p $(BUILD_DIR)/programs
	$(CC) $(ASFLAGS) -o $@ $<

$(BUILD_DIR)/programs/%.hex: $(BUILD_DIR)/programs/%.elf
	$(OBJCOPY) -O binary $< $(@:.hex=.bin)
	od -An -tx4 -v -w4 $(@:.hex=.bin) | sed 's/^ *//' > $@

$(CORE_DIR)/Vexn_core_tb: $(RTL) $(ROOT)/tb/exn_core_tb.sv $(ROOT)/tb/exn_core_main.cpp
	@mkdir -p $(CORE_DIR)
	cd $(ROOT) && $(VERILATOR) $(VFLAGS_CORE) --top-module exn_core_tb \
		--Mdir $(CORE_DIR) \
		-f rtl/filelist.f tb/exn_core_tb.sv $(ROOT)/tb/exn_core_main.cpp

sim-core: $(CORE_DIR)/Vexn_core_tb $(HEXES)
	@for prog in $(PROGS); do \
		for seed in $(SEEDS); do \
			$(CORE_DIR)/Vexn_core_tb \
				+HEX=$(BUILD_DIR)/programs/$$prog.hex \
				+SEED=$$seed \
				+VCD=$(BUILD_DIR)/$${prog}_seed$${seed}.vcd || exit 1; \
		done; \
	done

wave:
	$(MAKE) TRACE=1 SEEDS=0 sim-core

clean:
	rm -rf $(BUILD_DIR)
