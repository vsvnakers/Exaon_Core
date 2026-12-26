ROOT      := $(abspath ../..)
YOSYS     ?= yosys
BUILD_DIR ?= $(ROOT)/build/yosys
RTL       := $(addprefix $(ROOT)/,$(shell cat $(ROOT)/rtl/filelist.f))

.PHONY: all check synth clean

all: synth

check:
	cd $(ROOT) && $(YOSYS) -q -p "read_verilog $(shell cat $(ROOT)/rtl/filelist.f); hierarchy -check -top exn_axi4_top; proc; opt; check -assert"

synth: $(RTL) synth.ys
	@mkdir -p $(BUILD_DIR)
	cd $(ROOT) && $(YOSYS) -q -s flows/yosys/synth.ys
	@echo "Yosys synthesis complete: $(BUILD_DIR)/exn_axi4_top_synth.v"
	@tail -n 20 $(BUILD_DIR)/stat.rpt

clean:
	rm -rf $(BUILD_DIR)
