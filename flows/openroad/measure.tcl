set p /OpenROAD-flow-scripts/flow/platforms/nangate45
set sram [expr {[file exists x1-sram64] ? "fakeram45_64x32" : "fakeram45_256x32"}]
set lib $p/lib/NangateOpenCellLibrary_typical.lib
proc measure {stage} {
  puts "STAGE $stage"
  report_design_area
  report_worst_slack -max -digits 4
  report_worst_slack -min -digits 4
  report_tns
  if {![file exists x1-fp-issue]} {report_clock_min_period}
  report_checks -path_delay max -fields {capacitance slew fanout net} -digits 4 -group_path_count 3 > $stage.rpt
  report_checks -path_delay min -digits 4 > $stage.min.rpt
  write_db $stage.odb
}

set video [file exists video]
set banks 0
if {[file exists ic-sram]} {
    set f [open ic-sram r]
    set banks [expr {1 << ([gets $f]-5)}]
    close $f
    if {[file exists dc-sram]} {set banks [expr {2*$banks}]}
    read_liberty $p/lib/${sram}.lib
}
if {[file exists macros]} {
    set f [open macros r]
    set banks [gets $f]
    close $f
    read_liberty $p/lib/${sram}.lib
}
if {$video} {read_liberty $p/lib/fakeram45_1024x32.lib}
if {$::env(STAGE) eq "floorplan"} {
    read_lef $p/lef/NangateOpenCellLibrary.tech.lef
    read_lef $p/lef/NangateOpenCellLibrary.macro.mod.lef
    read_liberty $lib
    if {$video} {read_lef $p/lef/fakeram45_1024x32.lef}
    if {$banks} {read_lef $p/lef/${sram}.lef}
    read_verilog mapped.v
    if {[file exists x1-select]} {
        link_design x1_select
    } elseif {[file exists x1]} {
        set f [open x1 r]
        set name [gets $f]
        close $f
        if {$name in {x1_axi64 x1_serial x1_mmu x1_fp_issue}} {link_design $name} else {link_design x1_core}
    } elseif {[file exists prf-array]} {
        link_design x1_prf
    } elseif {[file exists prf]} {
        link_design x1_prf_bank
    } elseif {[file exists cv64]} {
        link_design cv
    } elseif {[file exists rv64]} {
        link_design exn_axi64
    } elseif {$video} {
        link_design exn_video
    } else {
        link_design exn_axi4_top
    }
    read_sdc constraint.sdc
    set site FreePDK45_38x28_10R_NP_162NW_34O
    if {$video} {
        initialize_floorplan -die_area {0 0 536 300} -core_area {2 2 534 298} -site $site
    } else {
        initialize_floorplan -utilization 45 -aspect_ratio 1 -core_space 2 -site $site
    }
    make_tracks
    if {$banks} {
        set i 0
        foreach inst [[ord::get_db_block] getInsts] {
            if {![[$inst getMaster] isBlock]} {continue}
            set xy [list [expr {16+106*$i}] 20]
            if {[file exists dc-sram]} {
                set xy [list [expr {16+130*($i%4)}] [expr {20+120*($i/4)}]]
            }
            if {[file exists macros]} {
                set cols [expr {int(ceil(sqrt($banks)))}]
                set xy [list [expr {18+103*($i%$cols)}] [expr {18+94*($i/$cols)}]]
            }
            place_macro -macro_name [$inst getName] -location $xy
            incr i
        }
        if {$i != $banks} {error "Expected $banks L1 SRAMs"}
    }
    if {$video} {
        set i 0
        foreach inst [[ord::get_db_block] getInsts] {
            if {![[$inst getMaster] isBlock]} {continue}
            set xy [list [expr {10+182*($i%3)}] [expr {10+171*($i/3)}]]
            place_macro -macro_name [$inst getName] -location $xy
            incr i
        }
        if {$i != 6} {error "Expected six framebuffer SRAMs"}
    }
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
if {[file exists x1-sram64]} {
    # The system netlist has very large control fanouts. Split them before
    # placement so raw, unbuffered slew does not dominate timing estimates.
    repair_design -pre_placement
    measure buffered
    global_placement -density 0.65 -skip_initial_place -overflow 0.2 -bin_grid_count 256 -init_density_penalty 0.08
} else {
    global_placement -density 0.65 -skip_initial_place -overflow 0.2
}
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
