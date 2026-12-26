ROOT := $(abspath ../..)

TOPLEVEL_LANG ?= verilog
SIM           ?= verilator
TOPLEVEL      := exn_axi4_top
MODULE        := test_smoke
SIM_BUILD     := $(ROOT)/build/cocotb

VERILOG_SOURCES := $(addprefix $(ROOT)/,$(shell cat $(ROOT)/rtl/filelist.f))

ifeq ($(SIM),verilator)
EXTRA_ARGS += --Wno-UNUSED
endif

COCOTB_MAKEFILES := $(shell cocotb-config --makefiles 2>/dev/null)

ifneq ($(COCOTB_MAKEFILES),)
include $(COCOTB_MAKEFILES)/Makefile.sim
else
.PHONY: sim clean
sim:
	@echo "cocotb not found. Install with: pip install cocotb"
	@exit 1
clean:
	rm -rf $(SIM_BUILD) results.xml __pycache__
endif
