module exn_core #(
    parameter [31:0] RESET_PC            = 32'h8000_0000,
    parameter        ICACHE_INDEX_BITS   = 4,
    parameter        ICACHE_BURST_ENABLE = 0,
    parameter        DCACHE_INDEX_BITS   = 4,
    parameter        ENABLE_CLINT        = 1,
    parameter [15:0] CLINT_BASE_HI       = 16'h0200,
    parameter        MTIME_DIV           = 1,
    parameter        ENABLE_PLIC         = 0,
    parameter        ENABLE_UART         = 0
)(
    input         clk,
    input         rst,
    output [31:0] debug_pc,
    output [31:0] debug_a0,
    output        uart_tx_valid,
    output [7:0]  uart_tx_data,
    input         uart_rx_valid,
    input  [7:0]  uart_rx_data,
    output        uart_rx_ready,
    output reg    retire_valid,
    output reg    retire_ebreak,
    output reg [31:0] retire_pc,
    output reg [31:0] retire_inst,
    output reg    retire_wen,
    output reg [4:0]  retire_rd,
    output reg [31:0] retire_wdata,
    output reg    retire_trap,
    output reg    retire_irq,
    output reg [31:0] retire_trap_pc,
    output reg [31:0] retire_trap_cause,
    output reg    bus_fault,
    output        perf_icache_hit,
    output        perf_icache_miss,
    output        perf_dcache_hit,
    output        perf_dcache_miss,
    output reg    perf_branch_resolved,
    output reg    perf_branch_mispred,
    output        arvalid,
    input         arready,
    output [31:0] araddr,
    output [7:0]  arlen,
    output [2:0]  arsize,
    input         rvalid,
    input         rlast,
    output        rready,
    input  [31:0] rdata,
    input  [1:0]  rresp,
    output        awvalid,
    input         awready,
    output [31:0] awaddr,
    output [7:0]  awlen,
    output [2:0]  awsize,
    output        wvalid,
    input         wready,
    output [31:0] wdata,
    output [3:0]  wstrb,
    output        wlast,
    input         bvalid,
    output        bready,
    input  [1:0]  bresp
);
    localparam [2:0] MEM_DONE        = 3'd0,
                     MEM_REQ         = 3'd1,
                     MEM_WAIT        = 3'd2,
                     MEM_AMO_RD_REQ  = 3'd3,
                     MEM_AMO_RD_WAIT = 3'd4,
                     MEM_AMO_WR_REQ  = 3'd5,
                     MEM_AMO_WR_WAIT = 3'd6;

    reg        id_valid, ex_valid, mem_valid, wb_valid;
    reg [31:0] id_pc, id_inst, id_raw_inst, id_pred_target, id_fault_addr;
    reg        id_is_rvc, id_rvc_illegal, id_pred_taken;
    reg [1:0]  id_fault;
    reg [31:0] ex_pc, ex_inst, ex_raw_inst, ex_rs1, ex_rs2, ex_pred_target, ex_fault_addr;
    reg        ex_is_rvc, ex_rvc_illegal, ex_pred_taken;
    reg [1:0]  ex_fault;
    reg [31:0] mem_pc, mem_inst, mem_addr, mem_result, mem_amo_src2, mem_amo_wdata;
    wire [31:0] mem_rs2 = mem_result;
    reg [4:0]  mem_rd, wb_rd;
    reg [4:0]  mem_amo_op;
    reg        mem_regwrite, mem_read, mem_write, mem_is_lr, mem_is_sc;
    reg        mem_serial_q, mem_ebreak_q;
    reg [2:0]  mem_size;
    reg [2:0]  mem_phase;
    reg [31:0] wb_pc, wb_inst, wb_result;
    reg        wb_regwrite, wb_serial_q, wb_ebreak_q;
    reg        muldiv_started, muldiv_ready;
    reg        fence_done;

    // RV32A LR/SC single-hart reservation register
    reg        lr_valid;
    reg [31:2] lr_addr;

    wire [31:0] rf_rs1, rf_rs2, ex_imm;
    wire [31:0] ex_alu, ex_result, ex_op1, ex_op2;
    wire [31:0] csr_rdata, mepc_out, sepc_out, trap_target_out, trap_cause_out;
    wire [1:0]  cur_priv;
    wire [31:0] satp_out;
    wire        mstatus_mprv, mstatus_sum, mstatus_mxr;
    wire [1:0]  mstatus_mpp;
    wire        mstatus_tvm, mstatus_tw, mstatus_tsr;
    wire [63:0] clint_mtime;
    wire        sw_irq, ext_irq_m, ext_irq_s;
    wire [31:0] id_rs1_value, id_rs2_value;
    wire [31:0] ifu_rdata, lsu_rdata;
    wire [1:0]  ifu_resp_err, lsu_resp;
    wire        ifu_req_valid, ifu_req_ready, ifu_resp_valid, ifu_resp_ready;
    wire [31:0] ifu_req_addr;
    wire        ic_req_valid, ic_req_ready, ic_resp_valid, ic_resp_ready;
    wire [31:0] ic_pa, ic_rdata;
    wire [1:0]  ic_resp;
    wire        dc_req_valid, dc_req_ready, dc_write, dc_resp_valid;
    wire [31:0] dc_pa, dc_wdata, dc_rdata;
    wire [2:0]  dc_size;
    wire [3:0]  dc_wstrb;
    wire [1:0]  dc_resp;
    wire        mmu_lsu_pf;
    wire        lsu_req_ready, lsu_resp_valid;
    wire        fetch_out_valid, fetch_out_is_rvc, fetch_out_rvc_illegal, fetch_out_pred_taken;
    wire [31:0] fetch_out_pc, fetch_out_inst, fetch_out_raw_inst, fetch_out_pred_target, fetch_out_fault_addr;
    wire [1:0]  fetch_out_fault;
    wire        fetch_pending;
    wire [31:0] fetch_issue_pc;
    wire [30:0] bpu_pred_pc_hw;
    wire        bpu_pred_taken;
    wire [31:0] bpu_pred_target;
    wire        mem_ifu_req_valid, mem_ifu_req_ready, mem_ifu_resp_valid, mem_ifu_resp_last;
    wire [31:0] mem_ifu_addr, mem_ifu_rdata;
    wire [7:0]  mem_ifu_len;
    wire [1:0]  mem_ifu_resp;
    wire        mem_lsu_rd_req_valid, mem_lsu_rd_req_ready, mem_lsu_rd_resp_valid, mem_lsu_rd_resp_last;
    wire [31:0] mem_lsu_rd_addr, mem_lsu_rd_rdata;
    wire [7:0]  mem_lsu_rd_len;
    wire [2:0]  mem_lsu_rd_size;
    wire [1:0]  mem_lsu_rd_resp;
    wire        mem_lsu_wr_req_valid, mem_lsu_wr_req_ready;
    wire [31:0] mem_lsu_wr_addr, mem_lsu_wr_wdata;
    wire [7:0]  mem_lsu_wr_len;
    wire [2:0]  mem_lsu_wr_size;
    wire        mem_lsu_wr_wvalid, mem_lsu_wr_wready, mem_lsu_wr_wlast;
    wire [3:0]  mem_lsu_wr_wstrb;
    wire        mem_lsu_wr_bvalid;
    wire [1:0]  mem_lsu_wr_bresp;
    wire        dcache_flush_done;
    wire        arb_arvalid, arb_arready, arb_rvalid, arb_rready;
    wire        arb_awvalid, arb_awready, arb_wvalid, arb_wready;
    wire        arb_bvalid, arb_bready, arb_rlast;
    wire [31:0] arb_araddr, arb_awaddr, arb_rdata, arb_wdata;
    wire [3:0]  arb_wstrb;
    wire [1:0]  arb_rresp, arb_bresp;
    wire        timer_irq, irq_pending;
    wire        ex_jump, ex_regwrite, ex_read, ex_write;
    wire        ex_srca, ex_srcb, ex_csr, ex_mext, ex_amo, ex_mret, ex_sret, ex_sfence_vma, ex_wfi, ex_ecall;
    wire [2:0]  ex_size, ex_branch;
    wire [3:0]  ex_aluctrl;
    wire [1:0]  ex_mux, ex_csrop;
    wire        ex_branch_taken, muldiv_done, csr_valid;
    wire [31:0] muldiv_result;
    wire [31:0] amo_alu_out;

    function automatic legal_amo(input [4:0] funct5, input [4:0] rs2_f, input [2:0] funct3);
        begin
            if (funct3 != 3'b010) begin
                legal_amo = 1'b0;
            end else begin
                case (funct5)
                    5'b00010: legal_amo = (rs2_f == 5'd0); // LR.W requires rs2 == 0
                    5'b00011, 5'b00001, 5'b00000, 5'b00100,
                    5'b01100, 5'b01000, 5'b10000, 5'b10100,
                    5'b11000, 5'b11100: legal_amo = 1'b1;
                    default: legal_amo = 1'b0;
                endcase
            end
        end
    endfunction

    function automatic legal_encoding(input [31:0] inst);
        begin
            case (inst[6:0])
                7'h37, 7'h17, 7'h6f: legal_encoding = 1'b1;
                7'h67: legal_encoding = (inst[14:12] == 3'd0);
                7'h63: legal_encoding = (inst[14:12] != 3'd2) && (inst[14:12] != 3'd3);
                7'h03: legal_encoding = (inst[14:12] == 3'd0) || (inst[14:12] == 3'd1) ||
                                        (inst[14:12] == 3'd2) || (inst[14:12] == 3'd4) ||
                                        (inst[14:12] == 3'd5);
                7'h23: legal_encoding = (inst[14:12] <= 3'd2);
                7'h2f: legal_encoding = legal_amo(inst[31:27], inst[24:20], inst[14:12]);
                7'h33: legal_encoding = (inst[31:25] == 7'd0) || (inst[31:25] == 7'd1) ||
                                        ((inst[31:25] == 7'h20) &&
                                         ((inst[14:12] == 3'd0) || (inst[14:12] == 3'd5)));
                7'h13: legal_encoding = (inst[14:12] == 3'd1) ? (inst[31:25] == 7'd0) :
                                        (inst[14:12] == 3'd5) ?
                                        ((inst[31:25] == 7'd0) || (inst[31:25] == 7'h20)) : 1'b1;
                7'h0f: legal_encoding = (inst[14:12] == 3'd0) || (inst[14:12] == 3'd1);
                7'h73: legal_encoding = (inst[14:12] == 3'd0) ?
                                        ((inst == 32'h0000_0073) || (inst == 32'h0010_0073) ||
                                         (inst == 32'h3020_0073) || (inst == 32'h1020_0073) ||
                                         (inst == 32'h1050_0073) ||
                                         ((inst[31:25] == 7'b0001001) && (inst[11:7] == 5'd0))) :
                                        (inst[14:12] != 3'd4);
                default: legal_encoding = 1'b0;
            endcase
        end
    endfunction

    wire [4:0] id_rs1_idx = id_inst[19:15];
    wire [4:0] id_rs2_idx = id_inst[24:20];
    wire [4:0] ex_rd      = ex_inst[11:7];
    wire id_uses_rs1 = (id_inst[6:0] == 7'h33) || (id_inst[6:0] == 7'h13) ||
                       (id_inst[6:0] == 7'h03) || (id_inst[6:0] == 7'h23) ||
                       (id_inst[6:0] == 7'h2f) || (id_inst[6:0] == 7'h63) ||
                       (id_inst[6:0] == 7'h67) ||
                       ((id_inst[6:0] == 7'h73) && (id_inst[14:12] != 3'd0) && !id_inst[14]);
    wire id_uses_rs2 = (id_inst[6:0] == 7'h33) || (id_inst[6:0] == 7'h23) ||
                       (id_inst[6:0] == 7'h63) ||
                       ((id_inst[6:0] == 7'h2f) && (id_inst[31:27] != 5'b00010));

    wire id_serial   = (id_inst[6:0] == 7'h73) || (id_inst[6:0] == 7'h0f);
    wire ex_serial   = (ex_inst[6:0] == 7'h73) || (ex_inst[6:0] == 7'h0f);
    wire serial_busy = (ex_valid && ex_serial) || (mem_valid && mem_serial_q) ||
                       (wb_valid && wb_serial_q);

    wire ex_is_ctrl     = (ex_inst[6:0] == 7'h63) || (ex_inst[6:0] == 7'h6f) ||
                          (ex_inst[6:0] == 7'h67);
    wire ex_is_cond     = (ex_inst[6:0] == 7'h63);
    wire ex_rd_link     = (ex_rd == 5'd1) || (ex_rd == 5'd5);
    wire ex_rs1_link    = (ex_inst[19:15] == 5'd1) || (ex_inst[19:15] == 5'd5);
    wire ex_is_call     = ((ex_inst[6:0] == 7'h6f) || (ex_inst[6:0] == 7'h67)) && ex_rd_link;
    wire ex_is_ret      = (ex_inst[6:0] == 7'h67) && !ex_rd_link && ex_rs1_link;

    wire ex_fence         = (ex_inst[6:0] == 7'h0f);
    wire ex_amo_is_lr     = ex_amo && (ex_inst[31:27] == 5'b00010);
    wire ex_amo_is_sc     = ex_amo && (ex_inst[31:27] == 5'b00011);
    wire dcache_flush_req = ex_valid && ex_fence && !ex_exception && !fence_done;

    // MEM stage D-Cache / AMO control
    wire sc_reserved       = lr_valid && (lr_addr == mem_addr[31:2]);
    wire mem_sc_fail_now   = mem_valid && (mem_phase == MEM_REQ) && mem_is_sc && !sc_reserved;
    wire mem_dcache_req    = mem_valid && (
                               ((mem_phase == MEM_REQ) && (!mem_is_sc || sc_reserved)) ||
                               (mem_phase == MEM_AMO_RD_REQ) ||
                               (mem_phase == MEM_AMO_WR_REQ)
                             );
    wire mem_dcache_write  = (mem_phase == MEM_AMO_WR_REQ) ? 1'b1 :
                             (mem_phase == MEM_AMO_RD_REQ) ? 1'b0 : mem_write;
    wire [31:0] mem_dcache_wdata = (mem_phase == MEM_AMO_WR_REQ) ? mem_amo_wdata : store_data;
    wire [3:0]  mem_dcache_wstrb = (mem_phase == MEM_AMO_WR_REQ) ? 4'b1111       : store_mask;

    wire mem_lsu_hit_now    = mem_valid && (mem_phase == MEM_REQ) && (!mem_is_sc || sc_reserved) &&
                              lsu_req_ready && lsu_resp_valid;
    wire mem_lsu_wait_done  = mem_valid && (mem_phase == MEM_WAIT) && lsu_resp_valid;
    wire mem_amo_rd_done    = mem_valid && (
                                ((mem_phase == MEM_AMO_RD_REQ) && lsu_req_ready && lsu_resp_valid) ||
                                ((mem_phase == MEM_AMO_RD_WAIT) && lsu_resp_valid)
                              );
    wire mem_amo_wr_done    = mem_valid && (
                                ((mem_phase == MEM_AMO_WR_REQ) && lsu_req_ready && lsu_resp_valid) ||
                                ((mem_phase == MEM_AMO_WR_WAIT) && lsu_resp_valid)
                              );

    wire mem_amo_active     = (mem_phase == MEM_AMO_RD_REQ) || (mem_phase == MEM_AMO_RD_WAIT) ||
                              (mem_phase == MEM_AMO_WR_REQ) || (mem_phase == MEM_AMO_WR_WAIT);
    wire mem_busy_dcache    = mem_valid && ((mem_phase == MEM_WAIT) ||
                                            (mem_phase == MEM_AMO_RD_WAIT) ||
                                            (mem_phase == MEM_AMO_WR_WAIT));
    wire mem_page_fault     = mem_valid && mmu_lsu_pf;
    wire [31:0] mem_pf_cause = (mem_write || mem_amo_active) ? 32'd15 : 32'd13;
    wire mem_trap_take      = mem_page_fault && !wb_valid && !fetch_pending;

    wire mem_transfer       = mem_valid && !mem_page_fault &&
                              ((mem_phase == MEM_DONE) || mem_sc_fail_now ||
                               mem_lsu_hit_now || mem_lsu_wait_done || mem_amo_wr_done);
    wire mem_ready          = !mem_valid || mem_transfer;

    wire ex_ready_value     = (!ex_mext || muldiv_ready || muldiv_done) && (!ex_fence || fence_done);
    wire ex_transfer        = ex_valid && !ex_exception && ex_ready_value && mem_ready &&
                              (!ex_serial || !fetch_pending);
    wire ex_actual_taken    = ex_branch_taken || ex_jump;
    wire [31:0] ex_actual_target = ex_mret ? mepc_out :
                                   ex_sret ? sepc_out :
                                   ((ex_inst[6:0] == 7'h67) ? {ex_alu[31:1], 1'b0} : ex_alu);
    wire [31:0] ex_fallthrough   = ex_pc + (ex_is_rvc ? 32'd2 : 32'd4);
    wire ex_mispredict      = (ex_actual_taken != ex_pred_taken) ||
                              (ex_actual_taken && (ex_actual_target != ex_pred_target));
    wire redirect           = ex_transfer && ex_mispredict;
    wire [31:0] redirect_pc = ex_actual_taken ? ex_actual_target : ex_fallthrough;

    // Alignment & exception checks (IALIGN=16 with RV32C: 2-byte targets are legal)
    wire [1:0] ex_addr_low      = ex_op1[1:0] + ex_imm[1:0];
    wire       csr_write_intent = (ex_csrop == 2'b01) || (ex_inst[19:15] != 5'd0);
    wire       ex_inst_pf       = (ex_fault == 2'b01);
    wire       ex_priv_illegal  = (ex_mret && (cur_priv != 2'b11)) ||
                                  (ex_sret && ((cur_priv == 2'b00) || ((cur_priv == 2'b01) && mstatus_tsr))) ||
                                  (ex_sfence_vma && ((cur_priv == 2'b00) || ((cur_priv == 2'b01) && mstatus_tvm))) ||
                                  (ex_wfi && ((cur_priv == 2'b00) || ((cur_priv == 2'b01) && mstatus_tw)));
    wire       ex_illegal       = !ex_inst_pf && (
                                    ex_rvc_illegal || !legal_encoding(ex_inst) || ex_priv_illegal ||
                                    (ex_csr && (!csr_valid ||
                                     ((ex_inst[31:30] == 2'b11) && csr_write_intent)))
                                  );
    wire       ex_bad_data      = !ex_inst_pf && !ex_illegal && (
                                    ((ex_read || ex_write) &&
                                      ((((ex_size == 3'd1) || (ex_size == 3'd5)) && ex_addr_low[0]) ||
                                       ((ex_size == 3'd2) && (ex_addr_low != 2'b00)))) ||
                                    (ex_amo && (ex_rs1[1:0] != 2'b00))
                                  );
    wire       ex_exception     = ex_inst_pf || ex_illegal || ex_bad_data || ex_ecall;
    wire [31:0] ecall_cause     = (cur_priv == 2'b11) ? 32'd11 :
                                  (cur_priv == 2'b01) ? 32'd9 : 32'd8;
    wire [31:0] exception_cause = ex_inst_pf    ? 32'd12 :
                                  ex_illegal    ? 32'd2 :
                                  ex_bad_data   ? ((ex_write || (ex_amo && !ex_amo_is_lr)) ? 32'd6 : 32'd4) :
                                                  ecall_cause;
    wire [31:0] exception_tval  = ex_inst_pf    ? ex_fault_addr :
                                  ex_illegal    ? ex_raw_inst :
                                  ex_bad_data   ? ex_alu : 32'b0;

    wire ex_trap_take = ex_valid && ex_exception && !mem_valid && !wb_valid && !fetch_pending;
    wire any_exc_take = mem_trap_take || ex_trap_take;
    wire [31:0] eff_exc_cause = mem_trap_take ? mem_pf_cause : exception_cause;
    wire [31:0] eff_exc_tval  = mem_trap_take ? mem_addr     : exception_tval;
    wire [31:0] eff_trap_epc  = irq_take      ? fetch_issue_pc :
                                mem_trap_take ? mem_pc : ex_pc;
    wire fence_flush  = ex_transfer && (ex_inst[6:0] == 7'h0f) && (ex_inst[14:12] == 3'b001);
    wire tlb_flush    = ex_transfer && (ex_sfence_vma ||
                         (ex_csr && csr_write_intent && (ex_inst[31:20] == 12'h180)));
    wire irq_take     = irq_pending && !fetch_pending && !id_valid &&
                        !ex_valid && !mem_valid && !wb_valid;

    wire ex_forward    = ex_valid && !ex_exception && ex_regwrite && (ex_rd != 5'd0) &&
                         !ex_read && !ex_amo && ex_ready_value;
    wire mem_forward   = mem_valid && mem_regwrite && (mem_rd != 5'd0) && (mem_phase == MEM_DONE);
    wire wb_forward    = wb_valid && wb_regwrite && (wb_rd != 5'd0);
    wire rs1_ex_match  = id_uses_rs1 && (id_rs1_idx != 5'd0) && ex_valid && ex_regwrite && (id_rs1_idx == ex_rd);
    wire rs2_ex_match  = id_uses_rs2 && (id_rs2_idx != 5'd0) && ex_valid && ex_regwrite && (id_rs2_idx == ex_rd);
    wire rs1_mem_match = id_uses_rs1 && (id_rs1_idx != 5'd0) && mem_valid && mem_regwrite && (id_rs1_idx == mem_rd);
    wire rs2_mem_match = id_uses_rs2 && (id_rs2_idx != 5'd0) && mem_valid && mem_regwrite && (id_rs2_idx == mem_rd);

    wire data_stall    = (rs1_ex_match ? !ex_forward : (rs1_mem_match && !mem_forward)) ||
                         (rs2_ex_match ? !ex_forward : (rs2_mem_match && !mem_forward));
    wire id_advance    = id_valid && (!ex_valid || ex_transfer) &&
                         !data_stall && !serial_busy && !redirect &&
                         (!id_serial || (!ex_valid && !mem_valid && !wb_valid));
    wire serial_enter   = id_advance && id_serial;
    wire redirect_any   = serial_enter || redirect || irq_take || any_exc_take;
    wire [31:0] ext_redirect_pc = any_exc_take ? trap_target_out :
                                  irq_take     ? trap_target_out :
                                  redirect     ? redirect_pc :
                                                 (id_pc + (id_is_rvc ? 32'd2 : 32'd4));

    wire if_hold_fetch  = (id_valid && id_serial) || serial_busy || irq_pending ||
                          mem_page_fault || (ex_valid && ex_exception);
    wire if_out_ready   = (!id_valid || id_advance) && !if_hold_fetch && !redirect_any;

    assign id_rs1_value = (rs1_ex_match && ex_forward)    ? ex_result :
                          (rs1_mem_match && mem_forward)  ? mem_result :
                          (wb_forward && (id_rs1_idx == wb_rd)) ? wb_result : rf_rs1;
    assign id_rs2_value = (rs2_ex_match && ex_forward)    ? ex_result :
                          (rs2_mem_match && mem_forward)  ? mem_result :
                          (wb_forward && (id_rs2_idx == wb_rd)) ? wb_result : rf_rs2;

    assign ex_op1    = ex_srca ? ex_rs1 : ex_pc;
    assign ex_op2    = ex_srcb ? ex_imm : ex_rs2;
    assign ex_result = ex_mext          ? muldiv_result :
                       (ex_mux == 2'b10) ? ex_fallthrough :
                       (ex_mux == 2'b11) ? csr_rdata : ex_alu;
    assign debug_pc  = fetch_issue_pc;

    wire [31:0] shifted_load = lsu_rdata >> ({3'b000, mem_addr[1:0]} << 3);
    wire [31:0] load_result  = (mem_size == 3'b000) ? {{24{shifted_load[7]}},  shifted_load[7:0]} :
                               (mem_size == 3'b001) ? {{16{shifted_load[15]}}, shifted_load[15:0]} :
                               (mem_size == 3'b010) ? shifted_load :
                               (mem_size == 3'b100) ? {24'b0, shifted_load[7:0]} :
                               (mem_size == 3'b101) ? {16'b0, shifted_load[15:0]} : 32'b0;
    wire [31:0] store_data   = mem_rs2 << ({3'b000, mem_addr[1:0]} << 3);
    wire [3:0]  store_mask   = (mem_size == 3'b000) ? (4'b0001 << mem_addr[1:0]) :
                               (mem_size == 3'b001) ? (4'b0011 << mem_addr[1:0]) : 4'b1111;
    wire [2:0]  access_size  = ((mem_size == 3'b000) || (mem_size == 3'b100)) ? 3'd0 :
                               ((mem_size == 3'b001) || (mem_size == 3'b101)) ? 3'd1 : 3'd2;

    wire [31:0] mem_wb_result = mem_sc_fail_now ? 32'd1 :
                                (mem_is_sc && (mem_lsu_hit_now || mem_lsu_wait_done)) ? 32'd0 :
                                (mem_read && (mem_lsu_hit_now || mem_lsu_wait_done))  ? load_result :
                                mem_result;

    wire store_commit_pulse = mem_valid && (
                                ((mem_phase == MEM_REQ) && mem_write && (!mem_is_sc || sc_reserved) && lsu_req_ready) ||
                                ((mem_phase == MEM_AMO_WR_REQ) && lsu_req_ready)
                              );

    always @(posedge clk) begin
        if (rst) begin
            id_valid       <= 1'b0;
            ex_valid       <= 1'b0;
            mem_valid      <= 1'b0;
            wb_valid       <= 1'b0;
            id_pc          <= 32'b0; id_inst <= 32'b0; id_raw_inst <= 32'b0;
            id_is_rvc      <= 1'b0;  id_rvc_illegal <= 1'b0;
            id_pred_taken  <= 1'b0;  id_pred_target <= 32'b0;
            id_fault       <= 2'b00; id_fault_addr <= 32'b0;
            ex_pc          <= 32'b0; ex_inst <= 32'b0; ex_raw_inst <= 32'b0;
            ex_rs1         <= 32'b0; ex_rs2 <= 32'b0;
            ex_is_rvc      <= 1'b0;  ex_rvc_illegal <= 1'b0;
            ex_pred_taken  <= 1'b0;  ex_pred_target <= 32'b0;
            ex_fault       <= 2'b00; ex_fault_addr <= 32'b0;
            mem_pc         <= 32'b0; mem_inst <= 32'b0; mem_addr <= 32'b0;
            mem_result     <= 32'b0; mem_amo_src2 <= 32'b0; mem_amo_wdata <= 32'b0;
            mem_rd         <= 5'd0;  mem_amo_op <= 5'd0;
            mem_regwrite   <= 1'b0;  mem_read <= 1'b0; mem_write <= 1'b0;
            mem_is_lr      <= 1'b0;  mem_is_sc <= 1'b0;
            mem_serial_q   <= 1'b0;  mem_ebreak_q <= 1'b0;
            mem_size       <= 3'd0;  mem_phase <= MEM_DONE;
            wb_pc          <= 32'b0; wb_inst <= 32'b0; wb_result <= 32'b0; wb_rd <= 5'd0;
            wb_regwrite    <= 1'b0;  wb_serial_q <= 1'b0; wb_ebreak_q <= 1'b0;
            retire_valid   <= 1'b0;  retire_ebreak <= 1'b0;
            retire_pc      <= 32'b0; retire_inst <= 32'b0;
            retire_wen     <= 1'b0;  retire_rd <= 5'd0; retire_wdata <= 32'b0;
            retire_trap    <= 1'b0;  retire_irq <= 1'b0;
            retire_trap_pc <= 32'b0; retire_trap_cause <= 32'b0;
            bus_fault      <= 1'b0;
            perf_branch_resolved <= 1'b0; perf_branch_mispred <= 1'b0;
            muldiv_started <= 1'b0;  muldiv_ready <= 1'b0;
            fence_done     <= 1'b0;
            lr_valid       <= 1'b0;  lr_addr <= 30'b0;
        end else begin
            retire_valid  <= wb_valid;
            retire_ebreak <= wb_valid && wb_ebreak_q;
            retire_wen    <= wb_valid && wb_regwrite && (wb_rd != 5'd0);
            if (wb_valid) begin
                retire_pc    <= wb_pc;
                retire_inst  <= wb_inst;
                retire_rd    <= wb_rd;
                retire_wdata <= wb_result;
            end
            retire_trap <= any_exc_take || irq_take;
            retire_irq  <= irq_take;
            if (any_exc_take || irq_take) begin
                retire_trap_pc    <= eff_trap_epc;
                retire_trap_cause <= trap_cause_out;
            end
            perf_branch_resolved <= ex_transfer && ex_is_ctrl;
            perf_branch_mispred  <= ex_transfer && ex_is_ctrl && ex_mispredict;

            if (ex_valid && (ex_fault == 2'b10))
                bus_fault <= 1'b1;

            // LR/SC reservation tracking
            if (any_exc_take || irq_take || (ex_transfer && (ex_mret || ex_sret))) begin
                lr_valid <= 1'b0;
            end else if (mem_valid && mem_is_lr && (mem_lsu_hit_now || mem_lsu_wait_done)) begin
                lr_valid <= 1'b1;
                lr_addr  <= mem_addr[31:2];
            end else if (mem_valid && mem_is_sc && (mem_sc_fail_now || mem_lsu_hit_now || mem_lsu_wait_done)) begin
                lr_valid <= 1'b0;
            end else if (store_commit_pulse && lr_valid && (mem_addr[31:2] == lr_addr)) begin
                lr_valid <= 1'b0;
            end

            wb_valid <= mem_transfer;
            if (mem_transfer) begin
                wb_pc       <= mem_pc;
                wb_inst     <= mem_inst;
                wb_result   <= mem_wb_result;
                wb_rd       <= mem_rd;
                wb_regwrite <= mem_regwrite;
                wb_serial_q <= mem_serial_q;
                wb_ebreak_q <= mem_ebreak_q;
                if ((mem_lsu_hit_now || mem_lsu_wait_done || mem_amo_wr_done) && (lsu_resp != 2'b00))
                    bus_fault <= 1'b1;
            end

            // MEM phase FSM
            if (mem_valid) begin
                case (mem_phase)
                    MEM_REQ: begin
                        if ((!mem_is_sc || sc_reserved) && lsu_req_ready && !lsu_resp_valid)
                            mem_phase <= MEM_WAIT;
                    end
                    MEM_AMO_RD_REQ: begin
                        if (mem_amo_rd_done) begin
                            mem_result    <= lsu_rdata;
                            mem_amo_wdata <= amo_alu_out;
                            mem_phase     <= MEM_AMO_WR_REQ;
                            if (lsu_resp != 2'b00) bus_fault <= 1'b1;
                        end else if (lsu_req_ready) begin
                            mem_phase <= MEM_AMO_RD_WAIT;
                        end
                    end
                    MEM_AMO_RD_WAIT: begin
                        if (mem_amo_rd_done) begin
                            mem_result    <= lsu_rdata;
                            mem_amo_wdata <= amo_alu_out;
                            mem_phase     <= MEM_AMO_WR_REQ;
                            if (lsu_resp != 2'b00) bus_fault <= 1'b1;
                        end
                    end
                    MEM_AMO_WR_REQ: begin
                        if (lsu_req_ready && !lsu_resp_valid)
                            mem_phase <= MEM_AMO_WR_WAIT;
                    end
                    default: ;
                endcase
            end

            if (mem_trap_take) begin
                mem_valid <= 1'b0;
            end else if (mem_ready) begin
                mem_valid <= ex_transfer;
                if (ex_transfer) begin
                    mem_pc       <= ex_pc;
                    mem_inst     <= ex_raw_inst;
                    mem_addr     <= ex_alu;
                    mem_result   <= (ex_write || ex_amo_is_sc) ? ex_rs2 : ex_result;
                    mem_amo_src2 <= ex_rs2;
                    mem_amo_op   <= ex_inst[31:27];
                    mem_rd       <= ex_rd;
                    mem_regwrite <= ex_regwrite;
                    mem_read     <= ex_read || ex_amo_is_lr;
                    mem_write    <= ex_write || ex_amo_is_sc;
                    mem_is_lr    <= ex_amo_is_lr;
                    mem_is_sc    <= ex_amo_is_sc;
                    mem_serial_q <= ex_serial;
                    mem_ebreak_q <= (ex_inst == 32'h0010_0073);
                    mem_size     <= ex_size;
                    if (ex_amo && !ex_amo_is_lr && !ex_amo_is_sc)
                        mem_phase <= MEM_AMO_RD_REQ;
                    else if (ex_read || ex_write || ex_amo_is_lr || ex_amo_is_sc)
                        mem_phase <= MEM_REQ;
                    else
                        mem_phase <= MEM_DONE;
                end
            end

            if (ex_valid && ex_mext && !ex_exception && !mem_page_fault && !muldiv_started) muldiv_started <= 1'b1;
            if (ex_valid && ex_mext && muldiv_done) muldiv_ready <= 1'b1;
            if (ex_valid && ex_fence && dcache_flush_done) fence_done <= 1'b1;
            if (mem_trap_take) begin
                ex_valid       <= 1'b0;
                muldiv_started <= 1'b0;
                muldiv_ready   <= 1'b0;
                fence_done     <= 1'b0;
            end else if (!ex_valid || ex_transfer || ex_trap_take) begin
                ex_valid       <= id_advance;
                muldiv_started <= 1'b0;
                muldiv_ready   <= 1'b0;
                fence_done     <= 1'b0;
                if (id_advance) begin
                    ex_pc          <= id_pc;
                    ex_inst        <= id_inst;
                    ex_raw_inst    <= id_raw_inst;
                    ex_is_rvc      <= id_is_rvc;
                    ex_rvc_illegal <= id_rvc_illegal;
                    ex_rs1         <= id_rs1_value;
                    ex_rs2         <= id_rs2_value;
                    ex_pred_taken  <= id_pred_taken;
                    ex_pred_target <= id_pred_target;
                    ex_fault       <= id_fault;
                    ex_fault_addr  <= id_fault_addr;
                end
            end

            if (id_advance) id_valid <= 1'b0;
            if (fetch_out_valid && if_out_ready) begin
                id_valid       <= 1'b1;
                id_pc          <= fetch_out_pc;
                id_inst        <= fetch_out_inst;
                id_raw_inst    <= fetch_out_raw_inst;
                id_is_rvc      <= fetch_out_is_rvc;
                id_rvc_illegal <= fetch_out_rvc_illegal;
                id_pred_taken  <= fetch_out_pred_taken;
                id_pred_target <= fetch_out_pred_target;
                id_fault       <= fetch_out_fault;
                id_fault_addr  <= fetch_out_fault_addr;
            end
            if (redirect_any) begin
                id_valid <= 1'b0;
            end
        end
    end

    exn_ifetch #(
        .RESET_PC (RESET_PC)
    ) u_ifetch (
        .clk             (clk),
        .rst             (rst),
        .hold_fetch      (if_hold_fetch),
        .ext_redirect    (redirect_any),
        .ext_redirect_pc (ext_redirect_pc),
        .bpu_pred_pc_hw  (bpu_pred_pc_hw),
        .bpu_pred_taken  (bpu_pred_taken),
        .bpu_pred_target (bpu_pred_target),
        .ic_req_valid    (ifu_req_valid),
        .ic_req_ready    (ifu_req_ready),
        .ic_req_addr     (ifu_req_addr),
        .ic_resp_valid   (ifu_resp_valid),
        .ic_resp_ready   (ifu_resp_ready),
        .ic_resp_rdata   (ifu_rdata),
        .ic_resp_err     (ifu_resp_err),
        .out_valid       (fetch_out_valid),
        .out_ready       (if_out_ready),
        .out_pc          (fetch_out_pc),
        .out_inst        (fetch_out_inst),
        .out_raw_inst    (fetch_out_raw_inst),
        .out_is_rvc      (fetch_out_is_rvc),
        .out_rvc_illegal (fetch_out_rvc_illegal),
        .out_pred_taken  (fetch_out_pred_taken),
        .out_pred_target (fetch_out_pred_target),
        .out_fault       (fetch_out_fault),
        .out_fault_addr  (fetch_out_fault_addr),
        .ic_pending_out  (fetch_pending),
        .issue_pc_out    (fetch_issue_pc)
    );

    exn_imm_gen u_imm_gen (
        .inst    (ex_inst),
        .imm_out (ex_imm)
    );

    exn_decoder u_decoder (
        .inst      (ex_inst),
        .do_jump   (ex_jump),
        .reg_write (ex_regwrite),
        .mem_read  (ex_read),
        .mem_write (ex_write),
        .mem_size  (ex_size),
        .branch_op (ex_branch),
        .alu_ctrl  (ex_aluctrl),
        .alu_src_a (ex_srca),
        .alu_src_b (ex_srcb),
        .wb_sel    (ex_mux),
        .is_csr    (ex_csr),
        .csr_op    (ex_csrop),
        .is_m_ext      (ex_mext),
        .is_amo        (ex_amo),
        .is_mret       (ex_mret),
        .is_sret       (ex_sret),
        .is_sfence_vma (ex_sfence_vma),
        .is_wfi        (ex_wfi),
        .is_ecall      (ex_ecall)
    );

    exn_amo_alu u_amo_alu (
        .amo_op   (mem_amo_op),
        .old_val  (lsu_rdata),
        .src2_val (mem_amo_src2),
        .new_val  (amo_alu_out)
    );

    exn_regfile u_regfile (
        .clk      (clk),
        .waddr    (wb_rd),
        .wdata    (wb_result),
        .wen      (wb_valid && wb_regwrite),
        .raddr1   (id_rs1_idx),
        .raddr2   (id_rs2_idx),
        .rdata1   (rf_rs1),
        .rdata2   (rf_rs2),
        .debug_a0 (debug_a0)
    );

    exn_alu #(.COMBINATIONAL_MUL(0)) u_alu (
        .src_a    (ex_op1),
        .src_b    (ex_op2),
        .alu_ctrl (ex_aluctrl),
        .funct3   (ex_inst[14:12]),
        .is_m_ext (ex_mext),
        .alu_out  (ex_alu)
    );

    exn_branch u_branch (
        .rs1_val (ex_rs1),
        .rs2_val (ex_rs2),
        .funct3  (ex_branch),
        .taken   (ex_branch_taken)
    );

    exn_muldiv u_muldiv (
        .clk       (clk),
        .rst       (rst),
        .flush     (mem_trap_take),
        .start     (ex_valid && ex_mext && !ex_exception && !mem_page_fault && !muldiv_started),
        .operand_a (ex_rs1),
        .operand_b (ex_rs2),
        .funct3    (ex_inst[14:12]),
        .done      (muldiv_done),
        .result    (muldiv_result)
    );

    exn_csr u_csr (
        .clk             (clk),
        .rst             (rst),
        .csr_addr        (ex_inst[31:20]),
        .csr_wdata       (ex_inst[14] ? {27'b0, ex_inst[19:15]} : ex_rs1),
        .csr_op          (ex_csrop),
        .csr_we          (ex_transfer && ex_csr && csr_write_intent),
        .is_mret         (ex_transfer && ex_mret),
        .is_sret         (ex_transfer && ex_sret),
        .retire_pulse    (wb_valid),
        .sw_irq          (sw_irq),
        .timer_irq       (timer_irq),
        .ext_irq_m       (ext_irq_m),
        .ext_irq_s       (ext_irq_s),
        .mtime_in        (clint_mtime),
        .take_irq        (irq_take),
        .take_exception  (any_exc_take),
        .exception_cause (eff_exc_cause),
        .exception_tval  (eff_exc_tval),
        .epc             (eff_trap_epc),
        .csr_rdata       (csr_rdata),
        .csr_valid       (csr_valid),
        .priv_out        (cur_priv),
        .mepc_out        (mepc_out),
        .sepc_out        (sepc_out),
        .trap_target_out (trap_target_out),
        .trap_cause_out  (trap_cause_out),
        .irq_pending     (irq_pending),
        .satp_out        (satp_out),
        .mstatus_mprv    (mstatus_mprv),
        .mstatus_mpp     (mstatus_mpp),
        .mstatus_sum     (mstatus_sum),
        .mstatus_mxr     (mstatus_mxr),
        .mstatus_tvm     (mstatus_tvm),
        .mstatus_tw      (mstatus_tw),
        .mstatus_tsr     (mstatus_tsr)
    );

    exn_bpu #(
        .INDEX_BITS (5)
    ) u_bpu (
        .clk           (clk),
        .rst           (rst),
        .flush         (fence_flush || any_exc_take || irq_take || tlb_flush ||
                        (ex_transfer && (ex_mret || ex_sret))),
        .pred_pc_hw    (bpu_pred_pc_hw),
        .pred_taken    (bpu_pred_taken),
        .pred_target   (bpu_pred_target),
        .upd_valid     (ex_transfer && (ex_is_ctrl || ex_pred_taken)),
        .upd_pc_hw     (ex_pc[31:1]),
        .upd_is_rvc    (ex_is_rvc),
        .upd_is_ctrl   (ex_is_ctrl),
        .upd_is_cond   (ex_is_cond),
        .upd_is_call   (ex_is_call),
        .upd_is_ret    (ex_is_ret),
        .upd_taken     (ex_actual_taken),
        .upd_target_hw (ex_actual_target[31:1])
    );

    exn_mmu #(
        .TLB_ENTRIES (16)
    ) u_mmu (
        .clk            (clk),
        .rst            (rst),
        .cur_priv       (cur_priv),
        .satp           (satp_out),
        .mstatus_mprv   (mstatus_mprv),
        .mstatus_mpp    (mstatus_mpp),
        .mstatus_sum    (mstatus_sum),
        .mstatus_mxr    (mstatus_mxr),
        .flush_tlb      (tlb_flush),
        .if_req_valid   (ifu_req_valid),
        .if_req_ready   (ifu_req_ready),
        .if_va          (ifu_req_addr),
        .if_resp_valid  (ifu_resp_valid),
        .if_resp_ready  (ifu_resp_ready),
        .if_rdata       (ifu_rdata),
        .if_resp_err    (ifu_resp_err),
        .ic_req_valid   (ic_req_valid),
        .ic_req_ready   (ic_req_ready),
        .ic_pa          (ic_pa),
        .ic_resp_valid  (ic_resp_valid),
        .ic_resp_ready  (ic_resp_ready),
        .ic_rdata       (ic_rdata),
        .ic_resp        (ic_resp),
        .lsu_req_valid  (mem_dcache_req),
        .lsu_req_ready  (lsu_req_ready),
        .lsu_write      (mem_dcache_write),
        .lsu_is_amo     (mem_amo_active),
        .lsu_busy_mem   (mem_busy_dcache),
        .lsu_va         (mem_addr),
        .lsu_size       (access_size),
        .lsu_wdata      (mem_dcache_wdata),
        .lsu_wstrb      (mem_dcache_wstrb),
        .lsu_resp_valid (lsu_resp_valid),
        .lsu_rdata      (lsu_rdata),
        .lsu_resp       (lsu_resp),
        .lsu_page_fault (mmu_lsu_pf),
        .lsu_fault_ack  (mem_trap_take),
        .dc_req_valid   (dc_req_valid),
        .dc_req_ready   (dc_req_ready),
        .dc_write       (dc_write),
        .dc_pa          (dc_pa),
        .dc_size        (dc_size),
        .dc_wdata       (dc_wdata),
        .dc_wstrb       (dc_wstrb),
        .dc_resp_valid  (dc_resp_valid),
        .dc_rdata       (dc_rdata),
        .dc_resp        (dc_resp)
    );

    exn_icache #(
        .INDEX_BITS   (ICACHE_INDEX_BITS),
        .BURST_ENABLE (ICACHE_BURST_ENABLE)
    ) u_icache (
        .clk             (clk),
        .rst             (rst),
        .cpu_req_valid   (ic_req_valid),
        .cpu_req_ready   (ic_req_ready),
        .cpu_addr        (ic_pa),
        .cpu_resp_valid  (ic_resp_valid),
        .cpu_resp_ready  (ic_resp_ready),
        .cpu_rdata       (ic_rdata),
        .cpu_resp        (ic_resp),
        .mem_req_valid   (mem_ifu_req_valid),
        .mem_req_ready   (mem_ifu_req_ready),
        .mem_addr        (mem_ifu_addr),
        .mem_len         (mem_ifu_len),
        .mem_resp_valid  (mem_ifu_resp_valid),
        .mem_resp_last   (mem_ifu_resp_last),
        .mem_rdata       (mem_ifu_rdata),
        .mem_resp        (mem_ifu_resp),
        .flush           (fence_flush),
        .invalidate      (store_commit_pulse),
        .invalidate_addr (dc_pa),
        .perf_hit        (perf_icache_hit),
        .perf_miss       (perf_icache_miss)
    );

    exn_dcache #(
        .SET_BITS (DCACHE_INDEX_BITS)
    ) u_dcache (
        .clk               (clk),
        .rst               (rst),
        .cpu_req_valid     (dc_req_valid),
        .cpu_req_ready     (dc_req_ready),
        .cpu_write         (dc_write),
        .cpu_addr          (dc_pa),
        .cpu_size          (dc_size),
        .cpu_wdata         (dc_wdata),
        .cpu_wstrb         (dc_wstrb),
        .cpu_resp_valid    (dc_resp_valid),
        .cpu_rdata         (dc_rdata),
        .cpu_resp          (dc_resp),
        .flush_req         (dcache_flush_req),
        .flush_done        (dcache_flush_done),
        .mem_rd_req_valid  (mem_lsu_rd_req_valid),
        .mem_rd_req_ready  (mem_lsu_rd_req_ready),
        .mem_rd_addr       (mem_lsu_rd_addr),
        .mem_rd_len        (mem_lsu_rd_len),
        .mem_rd_size       (mem_lsu_rd_size),
        .mem_rd_resp_valid (mem_lsu_rd_resp_valid),
        .mem_rd_resp_last  (mem_lsu_rd_resp_last),
        .mem_rd_rdata      (mem_lsu_rd_rdata),
        .mem_rd_resp       (mem_lsu_rd_resp),
        .mem_wr_req_valid  (mem_lsu_wr_req_valid),
        .mem_wr_req_ready  (mem_lsu_wr_req_ready),
        .mem_wr_addr       (mem_lsu_wr_addr),
        .mem_wr_len        (mem_lsu_wr_len),
        .mem_wr_size       (mem_lsu_wr_size),
        .mem_wr_wvalid     (mem_lsu_wr_wvalid),
        .mem_wr_wready     (mem_lsu_wr_wready),
        .mem_wr_wdata      (mem_lsu_wr_wdata),
        .mem_wr_wstrb      (mem_lsu_wr_wstrb),
        .mem_wr_wlast      (mem_lsu_wr_wlast),
        .mem_wr_bvalid     (mem_lsu_wr_bvalid),
        .mem_wr_bresp      (mem_lsu_wr_bresp),
        .perf_hit          (perf_dcache_hit),
        .perf_miss         (perf_dcache_miss)
    );

    exn_axi_arbiter u_arbiter (
        .clk               (clk),
        .rst               (rst),
        .ifu_req_valid     (mem_ifu_req_valid),
        .ifu_req_ready     (mem_ifu_req_ready),
        .ifu_addr          (mem_ifu_addr),
        .ifu_len           (mem_ifu_len),
        .ifu_resp_valid    (mem_ifu_resp_valid),
        .ifu_resp_last     (mem_ifu_resp_last),
        .ifu_rdata         (mem_ifu_rdata),
        .ifu_resp          (mem_ifu_resp),
        .lsu_rd_req_valid  (mem_lsu_rd_req_valid),
        .lsu_rd_req_ready  (mem_lsu_rd_req_ready),
        .lsu_rd_addr       (mem_lsu_rd_addr),
        .lsu_rd_len        (mem_lsu_rd_len),
        .lsu_rd_size       (mem_lsu_rd_size),
        .lsu_rd_resp_valid (mem_lsu_rd_resp_valid),
        .lsu_rd_resp_last  (mem_lsu_rd_resp_last),
        .lsu_rd_rdata      (mem_lsu_rd_rdata),
        .lsu_rd_resp       (mem_lsu_rd_resp),
        .lsu_wr_req_valid  (mem_lsu_wr_req_valid),
        .lsu_wr_req_ready  (mem_lsu_wr_req_ready),
        .lsu_wr_addr       (mem_lsu_wr_addr),
        .lsu_wr_len        (mem_lsu_wr_len),
        .lsu_wr_size       (mem_lsu_wr_size),
        .lsu_wr_wvalid     (mem_lsu_wr_wvalid),
        .lsu_wr_wready     (mem_lsu_wr_wready),
        .lsu_wr_wdata      (mem_lsu_wr_wdata),
        .lsu_wr_wstrb      (mem_lsu_wr_wstrb),
        .lsu_wr_wlast      (mem_lsu_wr_wlast),
        .lsu_wr_bvalid     (mem_lsu_wr_bvalid),
        .lsu_wr_bresp      (mem_lsu_wr_bresp),
        .arvalid           (arb_arvalid),
        .arready           (arb_arready),
        .araddr            (arb_araddr),
        .arlen             (arlen),
        .arsize            (arsize),
        .rvalid            (arb_rvalid),
        .rlast             (arb_rlast),
        .rready            (arb_rready),
        .rdata             (arb_rdata),
        .rresp             (arb_rresp),
        .awvalid           (arb_awvalid),
        .awready           (arb_awready),
        .awaddr            (arb_awaddr),
        .awlen             (awlen),
        .awsize            (awsize),
        .wvalid            (arb_wvalid),
        .wready            (arb_wready),
        .wdata             (arb_wdata),
        .wstrb             (arb_wstrb),
        .wlast             (wlast),
        .bvalid            (arb_bvalid),
        .bready            (arb_bready),
        .bresp             (arb_bresp)
    );

    exn_axi_router #(
        .ENABLE_CLINT  (ENABLE_CLINT),
        .CLINT_BASE_HI (CLINT_BASE_HI),
        .MTIME_DIV     (MTIME_DIV),
        .ENABLE_PLIC   (ENABLE_PLIC),
        .ENABLE_UART   (ENABLE_UART)
    ) u_router (
        .clk           (clk),
        .rst           (rst),
        .sw_irq        (sw_irq),
        .timer_irq     (timer_irq),
        .ext_irq_m     (ext_irq_m),
        .ext_irq_s     (ext_irq_s),
        .mtime_out     (clint_mtime),
        .uart_tx_valid (uart_tx_valid),
        .uart_tx_data  (uart_tx_data),
        .uart_rx_valid (uart_rx_valid),
        .uart_rx_data  (uart_rx_data),
        .uart_rx_ready (uart_rx_ready),
        .arvalid     (arb_arvalid),
        .arready     (arb_arready),
        .araddr      (arb_araddr),
        .rvalid      (arb_rvalid),
        .rlast       (arb_rlast),
        .rready      (arb_rready),
        .rdata       (arb_rdata),
        .rresp       (arb_rresp),
        .awvalid     (arb_awvalid),
        .awready     (arb_awready),
        .awaddr      (arb_awaddr),
        .wvalid      (arb_wvalid),
        .wready      (arb_wready),
        .wdata       (arb_wdata),
        .wstrb       (arb_wstrb),
        .bvalid      (arb_bvalid),
        .bready      (arb_bready),
        .bresp       (arb_bresp),
        .ext_arvalid (arvalid),
        .ext_arready (arready),
        .ext_araddr  (araddr),
        .ext_rvalid  (rvalid),
        .ext_rlast   (rlast),
        .ext_rready  (rready),
        .ext_rdata   (rdata),
        .ext_rresp   (rresp),
        .ext_awvalid (awvalid),
        .ext_awready (awready),
        .ext_awaddr  (awaddr),
        .ext_wvalid  (wvalid),
        .ext_wready  (wready),
        .ext_wdata   (wdata),
        .ext_wstrb   (wstrb),
        .ext_bvalid  (bvalid),
        .ext_bready  (bready),
        .ext_bresp   (bresp)
    );
endmodule
