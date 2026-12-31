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

# Prefer the local RV64 toolchain. macOS often lacks QEMU user mode.
ifeq ($(strip $(QEMU64)$(shell command -v qemu-riscv64)),)
all: docker-rv64
else
all: test-rv64-main
endif

doctor:
	@VERILATOR="$(VERILATOR)" YOSYS="$(YOSYS)" OBJCOPY="$(OBJCOPY)" ISA_ARCH="$(ISA_ARCH)" bash scripts/check_env.sh $(RVCC)

lint:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" lint VERILATOR=$(VERILATOR)
	$(MAKE) -C flows/zebu lint VERILATOR=$(VERILATOR)

.PHONY: test-bpu
test-bpu:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" sim-bpu VERILATOR=$(VERILATOR)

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

.PHONY: test-zb
test-zb:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" sim-bitmanip VERILATOR=$(VERILATOR)
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" sim-core VERILATOR=$(VERILATOR) ASM_PROGS=test_zb C_PROGS= SEEDS="$(SEEDS)"
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" sim-core VERILATOR=$(VERILATOR) ZB=1 SEEDS="$(SEEDS)"

.PHONY: bench
DCACHE_BITS ?= 4 5 6 7 8
bench:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/verilator" bench DCACHE_BITS="$(DCACHE_BITS)" SEEDS="$(SEEDS)"

test: lint test-bpu test-muldiv test-core sim-linux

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

.PHONY: compare compare-setup compare-rtl compare-programs compare-deps peers-deps
compare-deps:
	bash flows/compare/deps.sh compare

peers-deps:
	bash flows/compare/deps.sh peers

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

.PHONY: test-cache
test-cache:
	@mkdir -p "$(BUILD_DIR)"
	iverilog -g2012 -s exn_cache_tb -o "$(BUILD_DIR)/cache_tb" \
		rtl/cache/exn_sram_bank.v rtl/cache/exn_icache.v rtl/cache/exn_data_bank.v rtl/cache/exn_dcache.v tb/exn_cache_tb.sv
	vvp "$(BUILD_DIR)/cache_tb"
	iverilog -g2012 -s exn_ifetch_tb -o "$(BUILD_DIR)/ifetch_tb" \
		rtl/core/exn_rvc_dec.v rtl/core/exn_ifetch.v tb/exn_ifetch_tb.sv
	vvp "$(BUILD_DIR)/ifetch_tb"
	iverilog -g2012 -s exn_slot2_target_tb -o "$(BUILD_DIR)/slot2_tb" \
		rtl/core/exn_bpu.v tb/exn_slot2_target_tb.sv
	vvp "$(BUILD_DIR)/slot2_tb"
	iverilog -g2012 -s exn_data_bank_tb -o "$(BUILD_DIR)/data_bank_tb" \
		flows/openroad/dcache_bank.v tb/exn_data_bank_tb.sv
	vvp "$(BUILD_DIR)/data_bank_tb"

.PHONY: test-l2
test-l2:
	@mkdir -p "$(BUILD_DIR)"
	iverilog -g2012 -s exn_l2_tb -o "$(BUILD_DIR)/l2_tb" rtl/cache/exn_sram_bank.v rtl/bus/exn_axi_arbiter.v tb/exn_l2_tb.sv
	vvp "$(BUILD_DIR)/l2_tb"

.PHONY: check-banks
check-banks:
	YOSYS="$(YOSYS)" python3 flows/yosys/check_banks.py

.PHONY: test-soc bench-soc
test-soc: test-l3 test-video test-seip test-warp
	bash flows/soc/build.sh p1
	$(RVCC) -O2 -ffreestanding -nostdlib -march=$(ISA_ARCH) -mabi=ilp32 -Wl,-T,tb/programs/link.ld -Wl,--no-relax -o build/soc/dma.elf flows/compare/start.S tb/programs/test_dma.c
	$(OBJCOPY) -O binary build/soc/dma.elf build/soc/dma.bin
	build/soc/p1/Vexn_soc_tb build/soc/dma.bin 2 12
	build/soc/p1/Vexn_soc_tb build/soc/dma.bin 4 12

.PHONY: dma-boot
dma-boot:
	mkdir -p build/soc
	$(RVCC) -march=$(ISA_ARCH) -mabi=ilp32 -nostdlib -Wl,-Ttext=0x80a00000 -Wl,-e,_start -o build/soc/boot.elf tb/programs/dma_boot.S
	$(OBJCOPY) -O binary build/soc/boot.elf build/soc/boot.bin

bench-soc: test-soc compare-programs dma-boot
	for v in p0 wide l3_256x2 l3_512x2 large l2 caches boot0 boot1 boot8; do bash flows/soc/build.sh $$v || exit 1; done
	python3 flows/soc/bench.py

.PHONY: linux-soc linux-soc4 linux-demo bench-video
linux-soc: VIDEO_BITS=8
linux-soc4: VIDEO_BITS=7
linux-soc linux-soc4: firmware
	mkdir -p build/os
	$(VERILATOR) --cc --exe --build -j 4 --top-module exn_linux_soc_tb --Mdir build/os/$(subst linux-,,$@) -GL1_BITS=$(VIDEO_BITS) \
		-CFLAGS "-O3 -std=c++17 -DEXN_SOC" -f rtl/filelist.f -f rtl/soc/filelist.f \
		tb/exn_linux_soc_tb.sv $(CURDIR)/tb/exn_linux_main.cpp

bench-video: linux-soc linux-soc4
	python3 flows/video/bench.py

linux-demo: linux-soc
	build/os/soc/Vexn_linux_soc_tb --bios $(BUILD_DIR)/sw/rustsbi-exaon.bin --kernel build/os/Image \
		--dtb build/os/exaon.dtb --display build/os/screen --expect "STAR FERRY FRAME 4" --max-cycles 350000000

.PHONY: linux-image play
linux-image:
	bash sw/linux/demo/kernel.sh

play: linux-soc
	python3 sw/linux/demo/view.py

.PHONY: test-fabric
test-fabric:
	mkdir -p build/soc
	$(VERILATOR) --binary --timing -j 4 --top-module exn_fabric_tb --Mdir build/soc/unit \
		-f rtl/soc/filelist.f tb/exn_fabric_tb.sv
	build/soc/unit/Vexn_fabric_tb

.PHONY: test-video
test-video:
	mkdir -p build/video
	$(VERILATOR) --binary --timing -j 4 --top-module exn_video_tb --Mdir build/video/unit \
		rtl/soc/exn_video.sv tb/exn_video_tb.sv
	build/video/unit/Vexn_video_tb
	$(VERILATOR) --binary --timing -j 4 --top-module exn_video_mmio_tb --Mdir build/video/mmio \
		rtl/soc/exn_bus_pkg.sv rtl/soc/exn_video.sv rtl/soc/exn_video_mmio.sv tb/exn_video_mmio_tb.sv
	build/video/mmio/Vexn_video_mmio_tb

.PHONY: test-seip
test-seip:
	mkdir -p build/video
	iverilog -g2012 -s exn_seip_tb -o build/video/seip rtl/core/exn_csr.v tb/exn_seip_tb.sv
	vvp build/video/seip

WARP_RTL ?= rtl/gpu/exn_warp_load.sv
.PHONY: test-warp
test-warp:
	mkdir -p build/video
	$(VERILATOR) --binary --timing -j 4 --top-module exn_warp_tb --Mdir build/video/warp \
		rtl/cache/exn_sram_bank.v -f rtl/soc/filelist.f $(WARP_RTL) tb/exn_warp_tb.sv
	build/video/warp/Vexn_warp_tb $(WARP_ARGS)
	$(VERILATOR) --binary --timing -j 4 --top-module exn_warp_soc_tb --Mdir build/video/warp_soc \
		-f rtl/filelist.f -f rtl/soc/filelist.f $(WARP_RTL) tb/exn_warp_soc_tb.sv
	build/video/warp_soc/Vexn_warp_soc_tb

.PHONY: test-fpga fpga-hello
define fpga_image
	@mkdir -p "$(BUILD_DIR)/fpga"
	$(RVCC) -march=$(ISA_ARCH) -mabi=ilp32 -nostdlib -static -Wl,--build-id=none -Wl,-T,tb/programs/link.ld \
		-o "$(BUILD_DIR)/fpga/$(1).elf" $(2)
	$(OBJCOPY) -O binary "$(BUILD_DIR)/fpga/$(1).elf" "$(BUILD_DIR)/fpga/$(1).bin"
	python3 scripts/bin2hex.py "$(BUILD_DIR)/fpga/$(1).bin" "$(BUILD_DIR)/fpga/$(1).hex"
endef

fpga-hello:
	$(call fpga_image,hello,flows/fpga/hello.S)

test-fpga: fpga-hello
	$(VERILATOR) --lint-only -Wall --top-module exn_fpga_top -f rtl/filelist.f -f rtl/fpga/filelist.f
	iverilog -g2005 -tnull -s exn_fpga_top -f rtl/filelist.f -f rtl/fpga/filelist.f
	$(call fpga_image,test,tb/programs/test_fpga.S)
	iverilog -g2012 -s exn_fpga_tb -o "$(BUILD_DIR)/fpga/tb" -f rtl/filelist.f -f rtl/fpga/filelist.f tb/exn_fpga_tb.sv
	vvp "$(BUILD_DIR)/fpga/tb" "+HEX=$(BUILD_DIR)/fpga/test.hex" "+WORDS=$$(awk 'END {print NR}' "$(BUILD_DIR)/fpga/test.hex")"

	vvp "$(BUILD_DIR)/fpga/tb" +HELLO "+HEX=$(BUILD_DIR)/fpga/hello.hex" "+WORDS=$$(awk 'END {print NR}' "$(BUILD_DIR)/fpga/hello.hex")"

# Portable RTL check and resource estimate only. No board pins or vendor PHYs.
.PHONY: synth-fpga
synth-fpga:
	@mkdir -p "$(BUILD_DIR)/fpga"
	$(YOSYS) -q -l "$(BUILD_DIR)/fpga/xc7.log" -p 'read_verilog $(shell cat rtl/filelist.f rtl/fpga/filelist.f); synth_xilinx -family xc7 -top exn_fpga_top -noiopad; check -assert; stat -tech xilinx'

.PHONY: test-vector
test-vector: test-vector-unit
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/vector/off" sim-core \
		VERILATOR=$(VERILATOR) VECTOR=0 ASM_PROGS=test_vector_off C_PROGS= SEEDS="$(SEEDS)"
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/vector" sim-core \
		VERILATOR=$(VERILATOR) VECTOR=1 ISA_ARCH=rv32imac_zicsr_zve32x_zvl128b \
		ASM_PROGS="test_vector test_vector_fault test_zve32x" C_PROGS=test_vector_c \
		SEEDS="$(SEEDS)" SIM_ARGS=+DIFFTEST=0
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/vector" sim-core \
		VERILATOR=$(VERILATOR) VECTOR=1 ISA_ARCH=rv32imac_zicsr_zve32x_zvl128b \
		ASM_PROGS=test_vector_chain C_PROGS= \
		SEEDS="$(SEEDS)" SIM_ARGS="+DIFFTEST=0 +CHECK_CHAIN"

.PHONY: test-zve
test-zve: test-vector
	python3 flows/zve/diff.py

.PHONY: test-vector-unit
test-vector-unit:
	@mkdir -p $(BUILD_DIR)/vector/unit
	$(VERILATOR) --cc --exe --build -Wall --top-module exn_vector \
		--Mdir $(abspath $(BUILD_DIR))/vector/unit -CFLAGS "-std=c++17" \
		rtl/core/exn_div.v rtl/vector/exn_vector.v $(abspath tb/exn_vector_tb.cpp)
	$(BUILD_DIR)/vector/unit/Vexn_vector

.PHONY: bench-vector
bench-vector:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/vector" sim-core \
		VERILATOR=$(VERILATOR) VECTOR=1 ISA_ARCH=rv32imac_zicsr_zve32x_zvl128b \
		ASM_PROGS="bench_vector bench_vector_bytes bench_zve" C_PROGS= SEEDS="$(SEEDS)" DCACHE_INDEX_BITS=7 \
		SIM_ARGS="+DIFFTEST=0 +VECTOR_BENCH"

.PHONY: test-l3
test-l3: test-fabric
	$(VERILATOR) --binary --timing -j 4 --top-module exn_fabric_tb "-GTWO_WAY=1'b1" --Mdir build/soc/unit2 \
		-f rtl/soc/filelist.f tb/exn_fabric_tb.sv
	build/soc/unit2/Vexn_fabric_tb
	$(VERILATOR) --binary --timing -j 4 --top-module exn_l3_capacity_tb --Mdir build/soc/capacity \
		rtl/soc/exn_line_store.sv tb/exn_l3_capacity_tb.sv
	build/soc/capacity/Vexn_l3_capacity_tb

.PHONY: test-int8 test-dot docker-int8
test-int8: test-vector test-dot test-l3 bench-int8 test-int8-soc
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/int8/standard" sim-core \
		VERILATOR=$(VERILATOR) VECTOR=1 DP4A=0 ISA_ARCH=rv32imac_zicsr_zve32x_zvl128b \
		ASM_PROGS=test_int8 C_PROGS=test_int8_c SEEDS="$(SEEDS)" SIM_ARGS=+DIFFTEST=0

test-dot:
	@mkdir -p $(BUILD_DIR)/int8/dot
	$(VERILATOR) --cc --exe --build -Wall -DEXN_DP4A --top-module exn_vector \
		--Mdir $(abspath $(BUILD_DIR))/int8/dot -CFLAGS "-DEXN_DP4A -std=c++17" \
		rtl/core/exn_div.v rtl/vector/exn_vector.v $(abspath tb/exn_vector_tb.cpp)
	$(BUILD_DIR)/int8/dot/Vexn_vector
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/int8/custom" sim-core \
		VERILATOR=$(VERILATOR) VECTOR=1 DP4A=1 ISA_ARCH=rv32imac_zicsr_zve32x_zvl128b \
		ASM_PROGS=test_int8 C_PROGS= SEEDS="$(SEEDS)" SIM_ARGS=+DIFFTEST=0

docker-int8:
	docker build -f flows/int8/Dockerfile -t exaon-int8:dev .
	docker run --rm --network=none exaon-int8:dev

.PHONY: bench-int8
bench-int8:
	$(MAKE) -C flows/verilator BUILD_DIR="$(abspath $(BUILD_DIR))/int8/custom" sim-core \
		VERILATOR=$(VERILATOR) VECTOR=1 DP4A=1 ISA_ARCH=rv32imac_zicsr_zve32x_zvl128b \
		ASM_PROGS=bench_int8 C_PROGS= DCACHE_INDEX_BITS=7 SEEDS="$(SEEDS)" \
		SIM_ARGS="+DIFFTEST=0 +VECTOR_BENCH"

.PHONY: test-int8-soc
test-int8-soc: dma-boot
	bash flows/soc/build.sh int8
	$(RVCC) -march=rv32imac_zicsr_zve32x_zvl128b -mabi=ilp32 -nostdlib -static -DEXN_INT8_SOC \
		-Wl,--build-id=none -Wl,-T,tb/programs/link.ld -o build/soc/int8.elf tb/programs/bench_int8.S
	$(OBJCOPY) -O binary build/soc/int8.elf build/soc/int8.bin
	python3 flows/int8/check_soc.py

.PHONY: test-rv64-main docker-rv64-gc test-rv64 docker-rv64 test-rv64-system linux64-image test-linux64 docker-test-linux64 rv64-sim-image
test-rv64-main: test-rv64 test-rv64-system test-rv64-cache

test-rv64:
	TOOLCHAIN="$(TOOLCHAIN)" LLVM_BIN="$(LLVM_BIN)" RV_PREFIX="$(RV_PREFIX)" VERILATOR="$(VERILATOR)" bash flows/rv64/test.sh

rv64-sim-image:
	docker build -f flows/int8/Dockerfile -t exaon-rv64:dev .

docker-rv64: rv64-sim-image
	docker run --rm --network=none exaon-rv64:dev make test-rv64-main

test-rv64-system:
	TOOLCHAIN="$(TOOLCHAIN)" LLVM_BIN="$(LLVM_BIN)" RV_PREFIX="$(RV_PREFIX)" VERILATOR="$(VERILATOR)" bash flows/rv64/system.sh

linux64-image:
	bash sw/linux/rv64/image.sh

test-linux64:
	VERILATOR="$(VERILATOR)" bash flows/rv64/boot.sh

RV64_GC ?= 0
RV64_BYPASS ?= 0
RV64_CVFPU = --mount "type=bind,src=$(CURDIR)/third_party/cva6,dst=/exaon/third_party/cva6,readonly"
RV64_OS_DIR = $(CURDIR)/build/rv64/os$(if $(filter 1,$(RV64_GC)),-gc)

docker-test-linux64: rv64-sim-image
	docker run --rm --network=none --mount "type=bind,src=$(RV64_OS_DIR),dst=/images,readonly" \
		-e RV64_GC=$(RV64_GC) -e RV64_BYPASS=$(RV64_BYPASS) $(if $(filter 1,$(RV64_GC)),$(RV64_CVFPU)) \
		-e RV64_IMAGES=/images exaon-rv64:dev make test-linux64

.PHONY: compare-rv64
compare-rv64: compare-programs
	RV_PREFIX="$(RV_PREFIX)" JOBS="$(or $(JOBS),5)" bash flows/rv64/perf/compare.sh

.PHONY: test-rv64-gc test-rv64-act
test-rv64-gc:
	TOOLCHAIN="$(TOOLCHAIN)" LLVM_BIN="$(LLVM_BIN)" RV_PREFIX="$(RV_PREFIX)" bash flows/rv64/gc.sh

test-rv64-act: test-rv64-gc
	RV_PREFIX="$(RV_PREFIX)" JOBS="$(or $(JOBS),5)" python3 flows/rv64/act.py $(ACT_ARGS)

.PHONY: test-rv64-cache
test-rv64-cache:
	mkdir -p build/rv64/cache
	$(VERILATOR) --lint-only -Wall --top-module exn_cluster64 -f rtl/rv64/filelist.f -f rtl/rv64/cluster.f
	iverilog -g2012 -s exn_outer64_tb -o build/rv64/cache/outer rtl/rv64/exn_outer64.sv tb/exn_outer64_tb.sv
	vvp build/rv64/cache/outer
	iverilog -g2012 -s exn_outer64_random_tb -o build/rv64/cache/random rtl/rv64/exn_outer64.sv tb/exn_outer64_random_tb.sv
	vvp build/rv64/cache/random

docker-rv64-gc: rv64-sim-image
	docker run --rm --network=none $(RV64_CVFPU) \
		exaon-rv64:dev make test-rv64-gc

.PHONY: bench-rv64-cache
bench-rv64-cache:
	for variant in new nostream cluster; do bash flows/rv64/perf/build.sh $$variant || exit 1; done
	RV_PREFIX="$(RV_PREFIX)" python3 flows/rv64/perf/working_set.py

# Experimental bare-machine OoO core. The system target stays on P4.
.PHONY: x1-ref test-x1 test-x1-act bench-x1 model-x1 check-x1 bench-x1-cache bench-x1-uart
x1-ref: compare-setup
	bash flows/compare/programs.sh rv64
	bash flows/x1/reference.sh
	python3 flows/x1/run.py ref

.PHONY: test-x1-banks test-x1-select
test-x1-banks:
	mkdir -p build/x1/banks
	$(VERILATOR) --binary --timing --assert --top x1_banks_tb --Mdir build/x1/banks \
		rtl/x1/x1_pkg.sv rtl/x1/x1_prf_bank.sv rtl/x1/x1_prf.sv rtl/x1/x1_sram.sv rtl/x1/x1_cache.sv tb/x1_banks_tb.sv
	build/x1/banks/Vx1_banks_tb

test-x1-select:
	mkdir -p build/x1/select
	$(VERILATOR) --binary --timing --assert --top x1_select_tb --Mdir build/x1/select \
		rtl/x1/x1_select.sv tb/x1_select_tb.sv
	build/x1/select/Vx1_select_tb

test-x1: compare-setup test-x1-banks test-x1-select
	bash flows/x1/stress.sh four six safe wide outer

.PHONY: test-x1-system test-x1-linux docker-x1-wave
docker-x1-wave:
	@docker image inspect exaon-rv64:dev >/dev/null 2>&1 || $(MAKE) rv64-sim-image
	mkdir -p build/x1/waves
	docker run --rm --network none --user "$$(id -u):$$(id -g)" \
		-v "$(CURDIR):/src:ro" -v "$(CURDIR)/build/x1/waves:/out" -w /src \
		-e X1_WIDE=1 -e X1_VCD=/out/quasar-sys8.vcd \
		exaon-rv64:dev bash flows/x1/boot.sh wave

test-x1-system: compare-setup
	X1_FD=0 X1_WIDE=0 X1_MACRO=0 bash flows/x1/boot.sh directed
	X1_FD=0 X1_WIDE=0 X1_MACRO=1 bash flows/x1/boot.sh directed
	X1_FD=1 X1_WIDE=0 bash flows/x1/boot.sh directed
	X1_FD=1 X1_WIDE=1 bash flows/x1/boot.sh directed

test-x1-linux:
	bash flows/x1/boot.sh

.PHONY: test-x1-fd bench-x1-fd check-x1-fd
test-x1-fd: compare-setup
	X1_FD=1 bash flows/x1/stress.sh wide outer

check-x1-fd:
	bash flows/x1/check.sh wide-fd

test-x1-act: compare-setup
	ACT=1 bash flows/x1/build.sh wide
	PATH="$(CURDIR)/build/compare/xpack-riscv-none-elf-gcc-15.2.0-1/bin:$$PATH" python3 flows/x1/act.py $(ACT_ARGS)
	for v in four six; do ACT=1 bash flows/x1/build.sh $$v && \
	  PATH="$(CURDIR)/build/compare/xpack-riscv-none-elf-gcc-15.2.0-1/bin:$$PATH" python3 flows/x1/act.py --replay --variant $$v || exit 1; done
	python3 flows/x1/amo.py

bench-x1: x1-ref
	for v in p10 balanced p11 base four six safe coarse unified wide l1small outer; do \
	  bash flows/x1/build.sh $$v && python3 flows/x1/run.py $$v || exit 1; done
	python3 flows/x1/chains.py
	cmp build/x1/chains/results.csv flows/x1/p13-chains.csv
	python3 flows/x1/run.py wide --latency 12
	python3 flows/x1/report.py
	cmp build/x1/p13-results.csv flows/x1/p13-results.csv

.PHONY: bench-x1-system
bench-x1-system: x1-ref
	for v in sys2 sys8 phys8; do \
	  bash flows/x1/build.sh $$v && python3 flows/x1/run.py $$v || exit 1; done
	python3 flows/x1/report.py --system
	cmp build/x1/p19-system.csv flows/x1/p19-system.csv

.PHONY: bench-x1-macro
bench-x1-macro: x1-ref
	for v in wide macro; do \
	  bash flows/x1/build.sh $$v && python3 flows/x1/run.py $$v || exit 1; done
	cmp build/x1/wide/results.csv build/x1/macro/results.csv

bench-x1-fd: x1-ref
	bash flows/x1/reference.sh fd
	X1_FD=1 bash flows/x1/build.sh wide
	python3 flows/x1/run.py wide-fd
	python3 flows/x1/chains.py --extensions
	cmp build/x1/extensions/results.csv flows/x1/p17-extensions.csv

model-x1: x1-ref
	$(CXX) -std=c++17 -O3 -Wall -Wextra -Werror flows/x1/model.cpp -o build/x1/model
	python3 flows/x1/model.py

check-x1:
	bash flows/x1/check.sh

bench-x1-cache: compare-setup bench-rv64-cache
	bash flows/x1/reference.sh
	bash flows/x1/build.sh wide
	bash flows/x1/build.sh outer
	python3 flows/x1/cache.py
	cmp build/x1/p13-scans.csv flows/x1/p13-scans.csv

bench-x1-uart: compare-setup
	bash flows/compare/programs.sh rv64-xs
	python3 flows/x1/xiangshan.py verify
	bash flows/x1/reference.sh
	python3 flows/x1/run.py ref --uart
	bash flows/x1/build.sh wide
	python3 flows/x1/run.py wide --uart
	python3 flows/x1/report.py --uart
	cmp build/x1/p13-uart.csv flows/x1/p13-uart.csv
