# Standard SDC timing constraints for exn_axi4_top
set clk_name   core_clk
set clk_port   [get_ports clk]
set clk_period 5.0

create_clock -name $clk_name -period $clk_period $clk_port

set non_clock_inputs [lsearch -inline -all -not -exact [all_inputs] $clk_port]
set_input_delay  [expr $clk_period * 0.2] -clock $clk_name $non_clock_inputs
set_output_delay [expr $clk_period * 0.2] -clock $clk_name [all_outputs]

set_false_path -from [get_ports rst_n]
