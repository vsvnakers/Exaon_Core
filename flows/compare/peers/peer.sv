module peer(input logic clk,rst_n,iv,dv,
            input logic [31:0] ir,dr,
            output logic ireq,dreq,we,
            output logic [3:0] be,
            output logic [31:0] ia,da,wd);
`ifdef SCR1
  logic [1:0] width;
  logic [31:0] raw;
  assign be = (width==0 ? 4'h1 : width==1 ? 4'h3 : 4'hf) << da[1:0];
  assign wd = raw << (8*da[1:0]);
  logic [1:0] offset;
  always_ff @(posedge clk) offset <= da[1:0];
  scr1_core_top core(
    .clk(clk),.pwrup_rst_n(rst_n),.rst_n(rst_n),.cpu_rst_n(rst_n),.test_mode(1'b0),.test_rst_n(rst_n),
    .core_irq_lines_i(0),.tapc_trst_n(rst_n),.tapc_tck(0),.tapc_tms(0),.tapc_tdi(0),.tapc_fuse_idcode_i(1),
    .core_fuse_mhartid_i(0),.core_irq_soft_i(0),.core_irq_mtimer_i(0),.core_mtimer_val_i(0),
    .imem2core_req_ack_i(ireq),.core2imem_req_o(ireq),.core2imem_addr_o(ia),
    .imem2core_rdata_i(ir),.imem2core_resp_i(type_scr1_mem_resp_e'({1'b0,iv})),
    .dmem2core_req_ack_i(dreq),.core2dmem_req_o(dreq),.core2dmem_addr_o(da),
    .dmem2core_rdata_i(dr >> (8*offset)),.dmem2core_resp_i(type_scr1_mem_resp_e'({1'b0,dv})),
    .core2dmem_cmd_o(we),.core2dmem_width_o(width),.core2dmem_wdata_o(raw));
`else
`ifdef IBEX
  ibex_top #(.RV32M(ibex_pkg::RV32MSingleCycle),.WritebackStage(1),.BranchTargetALU(1),.BranchPredictor(1)) core (
    .ram_cfg_icache_tag_i('0),.ram_cfg_icache_data_i('0),.trvk_heap_base_addr_i(0),
    .instr_rdata_intg_i(0),.data_rdata_intg_i(0),.data_tag_i(0),
    .trvk_revbm_gnt_i(0),.trvk_revbm_rvalid_i(0),.trvk_revbm_rdata_i(0),
    .trvk_revbm_rdata_intg_i(0),.trvk_revbm_err_i(0),
    .scramble_key_valid_i(0),.scramble_key_i('0),.scramble_nonce_i('0),
    .test_en_i(0),.scan_rst_ni(rst_n),.fetch_enable_i(ibex_pkg::IbexMuBiOn),
    .mcounteren_writable_i(ibex_pkg::IbexMuBiOn),.boot_addr_i(32'h7fffff00),.hart_id_i(0),
    .irq_software_i(0),.irq_timer_i(0),.irq_external_i(0),.irq_fast_i(0),.irq_nm_i(0),
    .instr_err_i(0),.data_err_i(0),.cheriot_enable_i(ibex_pkg::IbexMuBiOff),.cheriot_enable_shadow_i(ibex_pkg::IbexMuBiOff),.cheriot_enable_cmp_i(ibex_pkg::IbexMuBiOff),
`else
`ifdef X
  cv32e40x_if_xif xif();
  cv32e40x_core core(
    .mimpid_patch_i(0),.time_i(0),.clic_irq_id_i(0),.clic_irq_level_i(0),
    .clic_irq_priv_i(0),.clic_irq_shv_i(0),
    .xif_compressed_if(xif),.xif_issue_if(xif),.xif_commit_if(xif),.xif_mem_if(xif),
    .xif_mem_result_if(xif),.xif_result_if(xif),.mhartid_i(0),.fencei_flush_ack_i(1),
    .instr_err_i(0),.data_err_i(0),.data_exokay_i(0),.wu_wfe_i(0),.clic_irq_i(0),
`else
  cv32e40p_top core(
    .pulp_clock_en_i(1),.hart_id_i(0),
`endif
    .dm_halt_addr_i(0),.dm_exception_addr_i(0),
    .boot_addr_i(32'h7fffff80),.fetch_enable_i(1),.irq_i(0),.mtvec_addr_i(32'h80000000),.scan_cg_en_i(0),
`endif
    .clk_i(clk),.rst_ni(rst_n),.debug_req_i(0),
    .instr_gnt_i(1),.instr_rvalid_i(iv),.instr_rdata_i(ir),.instr_req_o(ireq),.instr_addr_o(ia),
    .data_gnt_i(1),.data_rvalid_i(dv),.data_rdata_i(dr),.data_req_o(dreq),.data_addr_o(da),
    .data_we_o(we),.data_be_o(be),.data_wdata_o(wd));
`endif
endmodule
