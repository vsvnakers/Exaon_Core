set p /OpenROAD-flow-scripts/flow/platforms/nangate45
set sram [expr {[file exists x1-sram64] ? "fakeram45_64x32" : "fakeram45_256x32"}]
read_liberty $p/lib/NangateOpenCellLibrary_typical.lib
if {[file exists video]} {read_liberty $p/lib/fakeram45_1024x32.lib}
if {[file exists ic-sram] || [file exists macros]} {read_liberty $p/lib/${sram}.lib}
read_db cts.odb
read_sdc constraint.sdc
source $p/setRC.tcl
set_dont_use {AOI211_X1 OAI211_X1}
set_propagated_clock [all_clocks]
estimate_parasitics -placement
puts "STAGE restored"
report_worst_slack -max -digits 4
report_worst_slack -min -digits 4
# Optional exploratory run on a saved database with many failing endpoints.
# Keep the timing constraints, reports and pass criteria unchanged.
set setup_options {}
if {[file exists setup_iterations]} {
    set f [open setup_iterations r]
    set limit [string trim [read $f]]
    close $f
    if {![string is integer -strict $limit] || $limit < 1} {error "Invalid setup_iterations"}
    puts "Setup repair iteration limit: $limit"
    set setup_options [list -max_iterations $limit -skip_last_gasp]
}
repair_timing -setup -setup_margin 0.05 -repair_tns 100 {*}$setup_options
detailed_placement
estimate_parasitics -placement
repair_timing -hold -hold_margin 0.02
detailed_placement
check_placement
estimate_parasitics -placement
puts "STAGE closed"
report_design_area
report_worst_slack -max -digits 4
report_worst_slack -min -digits 4
report_tns
if {![file exists x1-fp-issue]} {report_clock_min_period}
report_checks -path_delay max -fields {capacitance slew fanout net} -digits 4 -group_path_count 3 > closed.rpt
report_checks -path_delay min -digits 4 -group_path_count 3 > closed.min.rpt
write_db closed.odb
