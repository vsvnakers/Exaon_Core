ROOT      := $(abspath ../..)
PLATFORM  ?= nangate45
ORFS_DIR  ?=
YOSYS     ?= yosys

.PHONY: preflight flow synth floorplan place cts route finish clean

preflight:
	$(MAKE) -C $(ROOT)/flows/yosys check YOSYS=$(YOSYS)
	@test -f $(CURDIR)/config.mk && test -f $(CURDIR)/constraint.sdc
	@echo "OpenROAD preflight OK (DESIGN=exn_axi4_top PLATFORM=$(PLATFORM))"

define run_orfs
	@if [ -z "$(ORFS_DIR)" ] || [ ! -d "$(ORFS_DIR)/flow" ]; then \
		echo "Set ORFS_DIR=/path/to/OpenROAD-flow-scripts to run physical design."; \
		exit 1; \
	fi
	$(MAKE) -C $(ORFS_DIR)/flow DESIGN_CONFIG=$(CURDIR)/config.mk PLATFORM=$(PLATFORM) $(1)
endef

flow:
	$(call run_orfs,)

synth:
	$(call run_orfs,synth)

floorplan:
	$(call run_orfs,floorplan)

place:
	$(call run_orfs,place)

cts:
	$(call run_orfs,cts)

route:
	$(call run_orfs,route)

finish:
	$(call run_orfs,finish)

clean:
	@if [ -n "$(ORFS_DIR)" ] && [ -d "$(ORFS_DIR)/flow" ]; then \
		$(MAKE) -C $(ORFS_DIR)/flow DESIGN_CONFIG=$(CURDIR)/config.mk PLATFORM=$(PLATFORM) clean_all; \
	fi
