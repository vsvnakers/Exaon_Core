# Source this file from a board project. The caller owns its top and pinout.
set exn_root [file normalize [file join [file dirname [info script]] ../..]]
set exn_sources {}
foreach exn_list {rtl/filelist.f rtl/fpga/filelist.f} {
    set exn_stream [open [file join $exn_root $exn_list] r]
    while {[gets $exn_stream exn_line] >= 0} {
        set exn_line [string trim $exn_line]
        if {$exn_line eq "" || [string match "#*" $exn_line]} {continue}
        set exn_file [file join $exn_root $exn_line]
        if {![file isfile $exn_file]} {error "Missing RTL file $exn_file"}
        lappend exn_sources $exn_file
    }
    close $exn_stream
}
