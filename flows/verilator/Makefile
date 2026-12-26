ROOT          := $(abspath ../..)
VERILATOR     ?= verilator
CROSS_COMPILE ?= riscv64-unknown-elf-
BUILD_DIR     ?= $(ROOT)/build/verilator
TRACE         ?= 0
SEEDS         ?= 0 1 7 42

CC      := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
RTL     := $(addprefix $(ROOT)/,$(shell cat $(ROOT)/rtl/filelist.f))

ASFLAGS := -march=rv32imac_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles \
           -Wl,-T,$(ROOT)/tb/programs/link.ld
CFLAGS  := -march=rv32imac_zicsr_zifencei -mabi=ilp32 -O2 -ffreestanding \
           -fno-builtin -nostdlib -nostartfiles -Wl,-T,$(ROOT)/tb/programs/link.ld

ASM_PROGS := smoke_rv32im exceptions test_isa_rv32im test_rv32ac test_priv_msu test_sv32_mmu bench_branch bench_mem bench_muldiv
C_PROGS   := bench_c_kernel test_cache_torture bench_real_suite
PROGS     := $(ASM_PROGS) $(C_PROGS)
HEXES     := $(addprefix $(BUILD_DIR)/programs/,$(addsuffix .hex,$(PROGS)))

VFLAGS_COMMON := --cc --exe --build -j 0
ifeq ($(TRACE),1)
CORE_DIR    := $(BUILD_DIR)/core_trace
VFLAGS_CORE := $(VFLAGS_COMMON) --trace
else
CORE_DIR    := $(BUILD_DIR)/core
VFLAGS_CORE := $(VFLAGS_COMMON)
endif

.PHONY: all lint sim-muldiv sim-core sim-linux wave clean

all: lint sim-muldiv sim-core

lint:
	cd $(ROOT) && $(VERILATOR) --lint-only -Wall --top-module exn_axi4_top -f rtl/filelist.f

MULDIV_RTL := $(ROOT)/rtl/core/exn_mul_pipe.v \
              $(ROOT)/rtl/core/exn_div.v \
              $(ROOT)/rtl/core/exn_muldiv.v

$(BUILD_DIR)/muldiv/Vexn_muldiv: $(MULDIV_RTL) $(ROOT)/tb/exn_muldiv_tb.cpp
	@mkdir -p $(BUILD_DIR)/muldiv
	$(VERILATOR) $(VFLAGS_COMMON) --top-module exn_muldiv \
		--Mdir $(BUILD_DIR)/muldiv \
		$(MULDIV_RTL) $(ROOT)/tb/exn_muldiv_tb.cpp

sim-muldiv: $(BUILD_DIR)/muldiv/Vexn_muldiv
	$<

$(BUILD_DIR)/programs/%.elf: $(ROOT)/tb/programs/%.S $(ROOT)/tb/programs/link.ld
	@mkdir -p $(BUILD_DIR)/programs
	$(CC) $(ASFLAGS) -o $@ $<

$(BUILD_DIR)/programs/%.elf: $(ROOT)/tb/programs/%.c $(ROOT)/tb/programs/crt0.S $(ROOT)/tb/programs/link.ld
	@mkdir -p $(BUILD_DIR)/programs
	$(CC) $(CFLAGS) -o $@ $(ROOT)/tb/programs/crt0.S $<

$(BUILD_DIR)/programs/%.hex: $(BUILD_DIR)/programs/%.elf
	$(OBJCOPY) -O binary $< $(@:.hex=.bin)
	od -An -tx4 -v -w4 $(@:.hex=.bin) | sed 's/^ *//' > $@

$(CORE_DIR)/Vexn_core_tb: $(RTL) $(ROOT)/tb/exn_core_tb.sv $(ROOT)/tb/exn_core_main.cpp $(ROOT)/tb/exn_difftest.hpp
	@mkdir -p $(CORE_DIR)
	cd $(ROOT) && $(VERILATOR) $(VFLAGS_CORE) --top-module exn_core_tb \
		--Mdir $(CORE_DIR) \
		-CFLAGS "-I$(ROOT)/tb -std=c++17" \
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

$(BUILD_DIR)/linux/Vexn_axi4_top: $(RTL) $(ROOT)/tb/exn_linux_main.cpp
	@mkdir -p $(BUILD_DIR)/linux
	cd $(ROOT) && $(VERILATOR) $(VFLAGS_COMMON) --top-module exn_axi4_top \
		--Mdir $(BUILD_DIR)/linux \
		-GICACHE_INDEX_BITS=7 -GDCACHE_INDEX_BITS=7 \
		-GICACHE_BURST_ENABLE=1 -GENABLE_CLINT=1 \
		-GENABLE_PLIC=1 -GENABLE_UART=1 -GMTIME_DIV=10 \
		-CFLAGS "-O3 -std=c++17" \
		-f rtl/filelist.f $(ROOT)/tb/exn_linux_main.cpp

$(BUILD_DIR)/programs/test_soc_uart_plic.bin: $(ROOT)/tb/programs/test_soc_uart_plic.S $(ROOT)/tb/programs/link.ld
	@mkdir -p $(BUILD_DIR)/programs
	$(CC) $(ASFLAGS) -o $(@:.bin=.elf) $<
	$(OBJCOPY) -O binary $(@:.bin=.elf) $@

sim-linux: $(BUILD_DIR)/linux/Vexn_axi4_top $(BUILD_DIR)/programs/test_soc_uart_plic.bin
	$(BUILD_DIR)/linux/Vexn_axi4_top --bios $(BUILD_DIR)/programs/test_soc_uart_plic.bin --rx "X" --expect "EXAON_SOC_UART_PLIC:X!" --max-cycles 200000

wave:
	$(MAKE) TRACE=1 SEEDS=0 sim-core

clean:
	rm -rf $(BUILD_DIR)
