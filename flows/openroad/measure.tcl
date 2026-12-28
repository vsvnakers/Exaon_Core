set p /OpenROAD-flow-scripts/flow/platforms/nangate45
set lib $p/lib/NangateOpenCellLibrary_typical.lib
proc measure {stage} {
  puts "STAGE $stage"
  report_design_area
  report_worst_slack -max -digits 4
  report_worst_slack -min -digits 4
  report_tns
  report_clock_min_period
  report_checks -path_delay max -fields {capacitance slew fanout net} -digits 4 -group_path_count 3 > $stage.rpt
  report_checks -path_delay min -digits 4 > $stage.min.rpt
  write_db $stage.odb
}

if {$::env(STAGE) eq "floorplan"} {
    read_lef $p/lef/NangateOpenCellLibrary.tech.lef
    read_lef $p/lef/NangateOpenCellLibrary.macro.mod.lef
    read_liberty $lib
    read_verilog mapped.v
    link_design exn_axi4_top
    read_sdc constraint.sdc
    initialize_floorplan -utilization 45 -aspect_ratio 1 -core_space 2 -site FreePDK45_38x28_10R_NP_162NW_34O
    make_tracks
    source $p/setRC.tcl
    measure floorplan
    exit
}

read_liberty $lib
read_db floorplan.odb
read_sdc constraint.sdc
source $p/setRC.tcl
place_pins -hor_layers metal3 -ver_layers metal2
repair_tie_fanout LOGIC0_X1/Z
repair_tie_fanout LOGIC1_X1/Z
buffer_ports
set_dont_use {AOI211_X1 OAI211_X1}
write_db pins.odb
global_placement -density 0.65 -skip_initial_place -overflow 0.2
write_db global.odb
estimate_parasitics -placement
repair_design
write_db repaired.odb
detailed_placement
estimate_parasitics -placement
measure placed
check_placement
clock_tree_synthesis -root_buf CLKBUF_X3 -buf_list {CLKBUF_X1 CLKBUF_X2 CLKBUF_X3} -sink_clustering_enable -sink_clustering_size 30 -sink_clustering_max_diameter 100
set_propagated_clock [all_clocks]
detailed_placement
check_placement
estimate_parasitics -placement
measure cts
