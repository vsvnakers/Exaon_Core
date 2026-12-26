ROOT      := $(abspath ../..)
VERILATOR ?= verilator
ZCUI      ?= zCui
BUILD_DIR ?= $(ROOT)/build/zebu

.PHONY: lint compile clean

lint:
	cd $(ROOT) && $(VERILATOR) --lint-only -Wall --top-module exn_zebu_top -f flows/zebu/filelist.f

compile:
	@command -v $(ZCUI) >/dev/null 2>&1 || { \
		echo "Synopsys ZeBu ($(ZCUI)) not found in PATH."; \
		echo "Run 'make -C flows/zebu lint' for local pre-emulation checks."; \
		exit 1; \
	}
	@mkdir -p $(BUILD_DIR)
	cd $(ROOT) && $(ZCUI) -c -work $(BUILD_DIR) -utf flows/zebu/project.utf

clean:
	rm -rf $(BUILD_DIR)
