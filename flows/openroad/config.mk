# OpenROAD-flow-scripts (ORFS) design configuration for Exaon

export DESIGN_NAME     = exn_axi4_top
export DESIGN_NICKNAME = exaon
export PLATFORM       ?= nangate45

EXAON_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../..)

export VERILOG_FILES = $(addprefix $(EXAON_ROOT)/,$(shell cat $(EXAON_ROOT)/rtl/filelist.f))
export SDC_FILE      = $(EXAON_ROOT)/flows/openroad/constraint.sdc

# Floorplan & placement targets (tune per PDK)
export CORE_UTILIZATION = 45
export CORE_ASPECT_RATIO = 1
export CORE_MARGIN       = 2
export PLACE_DENSITY     = 0.65
export TNS_END_PERCENT   = 100
