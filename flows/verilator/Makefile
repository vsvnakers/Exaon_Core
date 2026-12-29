ROOT      := $(abspath ../..)
VERILATOR ?= verilator
BUILD_DIR ?= $(ROOT)/build/verilator
TRACE     ?= 0
DCACHE_INDEX_BITS ?= 4
L2_INDEX_BITS ?= 0
SEEDS     ?= 0 1 7 42

include $(ROOT)/scripts/riscv.mk
RTL     := $(addprefix $(ROOT)/,$(shell cat $(ROOT)/rtl/filelist.f))

ASFLAGS := -march=$(ISA_ARCH) -mabi=ilp32 -fno-pie -no-pie -static -nostdlib -nostartfiles \
           -Wl,--build-id=none -Wl,-T,$(ROOT)/tb/programs/link.ld
# Keep directed assembly at the base ISA. The extension test selects its own
# opcodes. Let the compiler select Zba/Zbb instructions in the C workloads.
C_ARCH := $(if $(filter 1,$(ZB)),rv32imac_zicsr_zifencei_zba_zbb,$(ISA_ARCH))
CFLAGS  := -march=$(C_ARCH) -mabi=ilp32 -O2 -ffreestanding -fno-builtin \
           -fno-pie -no-pie -static -nostdlib -nostartfiles \
           -Wl,--build-id=none -Wl,-T,$(ROOT)/tb/programs/link.ld

PROGRAM_DIR := $(BUILD_DIR)/programs/$(TOOLCHAIN)
ASM_PROGS := test_dual test_scoreboard test_fence smoke_rv32im exceptions test_isa_rv32im test_rv32ac test_priv_msu test_sv32_mmu bench_branch bench_mem bench_muldiv
C_PROGS   := bench_c_kernel test_cache_torture bench_real_suite
ifeq ($(ZB),1)
ASM_PROGS += test_zb
PROGRAM_DIR := $(PROGRAM_DIR)_zb_c
ASFLAGS += -DEXN_ZBA_ZBB
endif
PROGS     := $(ASM_PROGS) $(C_PROGS)
HEXES     := $(addprefix $(PROGRAM_DIR)/,$(addsuffix .hex,$(PROGS)))

NPROC         := $(shell nproc 2>/dev/null || echo 4)
VFLAGS_COMMON := --cc --exe --build -j $(NPROC)
ifeq ($(TRACE),1)
CORE_DIR    := $(BUILD_DIR)/core_trace_d$(DCACHE_INDEX_BITS)
VFLAGS_CORE := $(VFLAGS_COMMON) --trace
else
CORE_DIR    := $(BUILD_DIR)/core_d$(DCACHE_INDEX_BITS)
VFLAGS_CORE := $(VFLAGS_COMMON)
endif

ifneq ($(L2_INDEX_BITS),0)
CORE_DIR := $(CORE_DIR)_l2_$(L2_INDEX_BITS)
VFLAGS_CORE += -GL2_INDEX_BITS=$(L2_INDEX_BITS)
endif

ifeq ($(ZB),1)
CORE_DIR := $(CORE_DIR)_zb
VFLAGS_CORE += -DEXN_ZBA_ZBB -CFLAGS -DEXN_ZBA_ZBB
endif

ifeq ($(VECTOR),1)
CORE_DIR := $(CORE_DIR)_vector
VFLAGS_CORE += -DEXN_VECTOR -GICACHE_INDEX_BITS=$(DCACHE_INDEX_BITS)
ifeq ($(DP4A),1)
CORE_DIR := $(CORE_DIR)_dp4a
VFLAGS_CORE += -DEXN_DP4A
ASFLAGS += -DEXN_DP4A
endif
endif

.PHONY: all lint sim-muldiv sim-core sim-linux wave clean

all: lint sim-muldiv sim-bpu sim-core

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

.SECONDARY: $(HEXES:.hex=.elf) $(HEXES:.hex=.bin)
$(PROGRAM_DIR)/bench_int8.elf: $(ROOT)/flows/int8/dot.S

$(PROGRAM_DIR)/%.elf: $(ROOT)/tb/programs/%.S $(ROOT)/tb/programs/link.ld
	@mkdir -p $(PROGRAM_DIR)
	$(RVCC) $(ASFLAGS) -o $@ $<

$(PROGRAM_DIR)/%.elf: $(ROOT)/tb/programs/%.c $(ROOT)/tb/programs/crt0.S $(ROOT)/tb/programs/link.ld
	@mkdir -p $(PROGRAM_DIR)
	$(RVCC) $(CFLAGS) -o $@ $(ROOT)/tb/programs/crt0.S $<

$(PROGRAM_DIR)/%.bin: $(PROGRAM_DIR)/%.elf
	$(OBJCOPY) -O binary $< $@

$(PROGRAM_DIR)/%.hex: $(PROGRAM_DIR)/%.bin $(ROOT)/scripts/bin2hex.py
	python3 $(ROOT)/scripts/bin2hex.py $< $@

$(CORE_DIR)/Vexn_core_tb: Makefile $(RTL) $(ROOT)/tb/exn_core_tb.sv $(ROOT)/tb/exn_core_main.cpp $(ROOT)/tb/exn_difftest.hpp
	@mkdir -p $(CORE_DIR)
	cd $(ROOT) && $(VERILATOR) $(VFLAGS_CORE) --top-module exn_core_tb -GDCACHE_INDEX_BITS=$(DCACHE_INDEX_BITS) \
		--Mdir $(CORE_DIR) \
		-CFLAGS "-I$(ROOT)/tb -std=c++17" \
		-f rtl/filelist.f tb/exn_core_tb.sv $(ROOT)/tb/exn_core_main.cpp

sim-core: $(CORE_DIR)/Vexn_core_tb $(HEXES:.hex=.elf) $(HEXES:.hex=.bin) $(HEXES)
	@for prog in $(PROGS); do \
		for seed in $(SEEDS); do \
			$(CORE_DIR)/Vexn_core_tb \
				+HEX=$(PROGRAM_DIR)/$$prog.hex \
				+SEED=$$seed $(SIM_ARGS) \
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

$(PROGRAM_DIR)/test_soc_uart_plic.bin: $(ROOT)/tb/programs/test_soc_uart_plic.S $(ROOT)/tb/programs/link.ld
	@mkdir -p $(PROGRAM_DIR)
	$(RVCC) $(ASFLAGS) -o $(@:.bin=.elf) $<
	$(OBJCOPY) -O binary $(@:.bin=.elf) $@

sim-linux: $(BUILD_DIR)/linux/Vexn_axi4_top $(PROGRAM_DIR)/test_soc_uart_plic.bin
	$(BUILD_DIR)/linux/Vexn_axi4_top --bios $(PROGRAM_DIR)/test_soc_uart_plic.bin --rx "X" --expect "EXAON_SOC_UART_PLIC:X!" --max-cycles 200000

wave:
	$(MAKE) TRACE=1 SEEDS=0 sim-core

clean:
	rm -rf $(BUILD_DIR)

.PHONY: bench
DCACHE_BITS ?= 4 5 6 7 8
REPORT_DIR := $(BUILD_DIR)/bench/$(notdir $(PROGRAM_DIR))
bench:
	@mkdir -p $(REPORT_DIR)
	@set -e; for bits in $(DCACHE_BITS); do \
		log="$(REPORT_DIR)/d$$bits.log"; \
		echo "Running D-cache index bits=$$bits ($$log)"; \
		$(MAKE) sim-core DCACHE_INDEX_BITS=$$bits SEEDS="$(SEEDS)" >"$$log" 2>&1 || \
			{ tail -30 "$$log"; exit 1; }; \
	done
	@python3 $(ROOT)/scripts/bench.py "$(REPORT_DIR)" "$(PROGRAM_DIR)" \
		"$(DCACHE_BITS)" "$(PROGS)" "$(SEEDS)" "$(C_ARCH)" \
		"$$($(RVCC) --version | head -1)" "$$($(VERILATOR) --version)"

.PHONY: sim-bpu
$(BUILD_DIR)/bpu/Vexn_bpu: $(ROOT)/rtl/core/exn_bpu.v $(ROOT)/tb/exn_bpu_tb.cpp
	@mkdir -p $(BUILD_DIR)/bpu
	$(VERILATOR) $(VFLAGS_COMMON) --top-module exn_bpu -GINDEX_BITS=6 \
		--Mdir $(BUILD_DIR)/bpu $^

sim-bpu: $(BUILD_DIR)/bpu/Vexn_bpu
	$<

.PHONY: sim-bitmanip
$(BUILD_DIR)/bitmanip/Vexn_bitmanip: $(ROOT)/rtl/core/exn_bitmanip.v $(ROOT)/tb/exn_bitmanip_tb.cpp
	@mkdir -p $(BUILD_DIR)/bitmanip
	$(VERILATOR) $(VFLAGS_COMMON) --top-module exn_bitmanip \
		--Mdir $(BUILD_DIR)/bitmanip $^

sim-bitmanip: $(BUILD_DIR)/bitmanip/Vexn_bitmanip
	$<
