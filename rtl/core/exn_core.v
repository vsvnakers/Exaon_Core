module exn_core #(
    parameter [31:0] RESET_PC            = 32'h8000_0000,
    parameter        ICACHE_INDEX_BITS   = 4,
    parameter        ICACHE_BURST_ENABLE = 0,
    parameter        DCACHE_INDEX_BITS   = 4,
    parameter        ENABLE_CLINT        = 1,
    parameter [15:0] CLINT_BASE_HI       = 16'h0200,
    parameter        MTIME_DIV           = 1,
    parameter        ENABLE_PLIC         = 0,
    parameter        ENABLE_UART         = 0,
    parameter        DUAL_ISSUE          = 1,
    parameter        L2_INDEX_BITS       = 0,
    parameter        UART_TX_CYCLES = 0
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
    output reg retire2_valid,
    output reg [31:0] retire2_pc,
    output reg [31:0] retire2_inst,
    output reg retire2_wen,
    output reg [4:0] retire2_rd,
    output reg [31:0] retire2_wdata,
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

    // A bundle has one shared lifetime. Lane 1 never advances alone after EX.
    reg id2_valid, id2_rvc, id2_pred;
    reg [31:0] id2_pc, id2_inst, id2_raw, id2_target;
    reg ex2_valid, ex2_rvc, ex2_pred, late3, late4;
    reg [31:0] ex2_pc, ex2_inst, ex2_raw, ex2_target, ex2_a_q, ex2_b_q;
    reg wb_valid, wb2_valid, wb_serial_q, wb_regwrite, wb_ebreak_q;
    reg [31:0] wb_pc, wb_inst, wb_result, wb2_pc, wb2_inst, wb2_result;
    reg [4:0] wb_rd, wb2_rd;
    reg mem2_valid, mr2_valid, commit2_valid, commit_valid;
    reg [31:0] mem2_pc, mem2_inst, mem2_result, mr2_pc, mr2_inst, mr2_result;
    reg [4:0] mem2_rd, mr2_rd, commit2_rd, commit_rd;
    reg [31:0] commit_pc, commit_inst, commit_data, commit2_pc, commit2_inst, commit2_data;
    reg commit_serial, commit_ebreak, commit_write;
    wire [31:0] rf3, rf4, ex2_result, ic_next_word;
    wire ic_wide, fetch2_valid, fetch2_rvc, bpu2_taken;
    wire [30:0] bpu2_pc;
    wire [31:0] bpu2_target, fetch2_inst, fetch2_raw;
    wire ex2_branch = ex2_valid && ex2_inst[6:0] == 7'h63;
    wire ex2_taken;
    wire [4:0] ex2_rd = ex2_branch ? 5'd0 : ex2_inst[11:7];

    reg        id_valid, ex_valid, mem_valid, mr_valid;
    reg [31:0] id_pc, id_inst, id_raw_inst, id_pred_target, id_fault_addr;
    reg        id_is_rvc, id_rvc_illegal, id_pred_taken;
    reg [1:0]  id_fault;
    reg [31:0] ex_pc, ex_inst, ex_raw_inst, ex_rs1_q, ex_rs2_q, ex_pred_target, ex_fault_addr;
    reg        ex_is_rvc, ex_rvc_illegal, ex_pred_taken;
    reg [1:0]  ex_fault;
    reg [31:0] mem_pc, mem_inst, mem_addr, mem_result, mem_amo_src2, mem_amo_wdata;
    wire [31:0] mem_rs2 = mem_result;
    reg [4:0]  mem_rd, mr_rd;
    reg [4:0]  mem_amo_op;
    reg        mem_regwrite, mem_read, mem_write, mem_is_lr, mem_is_sc;
    reg        mem_serial_q, mem_ebreak_q;
    reg [2:0]  mem_size;
    reg [2:0]  mem_phase;
    reg [31:0] mr_pc, mr_inst, mr_data;
    reg        mem_mul, ex_late1, ex_late2;
    wire       mul_done, div_done;
    wire [31:0] mul_result, div_result;
    reg mr_load, mr_fast;
    reg [2:0] mr_size;
    reg [1:0] mr_offset;
    wire fast_hit;
    wire [31:0] fast_data, mr_result;
    wire [31:0] ex_rs1 = ex_late1 ? mr_result : ex_rs1_q;
    wire [31:0] ex_rs2 = ex_late2 ? mr_result : ex_rs2_q;
    reg        mr_regwrite, mr_serial_q, mr_ebreak_q;
    reg        div_started, div_ready;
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
    wire dc_from_lsu, dc_tail_error;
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
    wire [31:0] fetch_issue_pc, fetch2_pc, fetch2_target;
    wire fetch2_pred;
    reg pd_valid, pd2_valid, id_legal, id2_legal;
    reg [129:0] pd_first, pd_second;
    reg [34:0] pd_fault_info;
    wire [31:0] pd_pc, pd_inst, pd_raw_inst, pd_pred_target, pd_fault_addr;
    wire [31:0] pd2_pc, pd2_inst, pd2_raw, pd2_target;
    wire pd_is_rvc, pd_pred_taken, pd_rvc_illegal, pd2_rvc, pd2_pred;
    wire [1:0] pd_fault;
    assign {pd_pc,pd_inst,pd_raw_inst,pd_is_rvc,pd_pred_taken,pd_pred_target}=pd_first;
    assign {pd2_pc,pd2_inst,pd2_raw,pd2_rvc,pd2_pred,pd2_target}=pd_second;
    assign {pd_rvc_illegal,pd_fault,pd_fault_addr}=pd_fault_info;
    reg spill0_valid, spill1_valid;
    reg [129:0] spill0, spill1;
    reg [34:0] spill_fault;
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
    wire        dcache_flush_done, ex_exception, irq_take;
    wire [31:0] store_data;
    wire [3:0]  store_mask;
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
    wire        ex_branch_taken, csr_valid;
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
    // Form dependency metadata in PD, including for a future promotion
    // from the younger slot. The scoreboard itself remains live in ID.
`ifdef EXN_VECTOR
    localparam HAS_VECTOR = 1'b1;
`else
    localparam HAS_VECTOR = 1'b0;
`endif
    function vector_opcode;
        input [6:0] op;
        begin
            vector_opcode = HAS_VECTOR && (op == 7'h57 || op == 7'h0b || op == 7'h07 || op == 7'h27);
        end
    endfunction
    function [3:0] predecode;
        input [31:0] inst;
        reg [6:0] op;
        reg rs1, rs2, serial;
        begin
            op = inst[6:0];
            rs1 = op == 7'h33 || op == 7'h13 || op == 7'h03 || op == 7'h23 ||
                  op == 7'h2f || op == 7'h63 || op == 7'h67 ||
                  (op == 7'h73 && inst[14:12] != 0 && !inst[14]);
            rs2 = op == 7'h33 || op == 7'h23 || op == 7'h63 ||
                  (op == 7'h2f && inst[31:27] != 5'b00010);
            if (vector_opcode(op)) begin
                rs1 = 1;
                rs2 = (op == 7'h57 && inst[31:25] == 7'h40 && inst[14:12] == 7) ||
                      ((op == 7'h07 || op == 7'h27) && inst[27:26] == 2);
            end
            serial = op == 7'h73 || op == 7'h0f;
            predecode = {legal_encoding(inst), serial, rs1, rs2};
        end
    endfunction
    wire [3:0] pd_info = predecode(pd_inst);
    wire [3:0] pd2_info = predecode(pd2_inst);
    reg id_serial, id_uses_rs1, id_uses_rs2, id2_serial, use3, use4;
    // Vector memory holds EX and waits for the older MEM request. The
    // non-faulting ALU can release EX before its final group writes back.
    wire ex_vec = vector_opcode(ex_inst[6:0]);
    wire v_cfg = ex_vec && ex_inst[6:0] == 7'h57 && ex_inst[14:12] == 7;
    wire v_scalar = v_cfg || (ex_vec && ex_inst[6:0] == 7'h57 &&
                    ex_inst[14:12] == 2 && ex_inst[31:26] == 16);
    wire ex_serial   = (ex_inst[6:0] == 7'h73) || (ex_inst[6:0] == 7'h0f);
    wire serial_busy = (ex_valid && ex_serial) || (mem_valid && mem_serial_q) ||
                       (mr_valid && mr_serial_q) || (wb_valid && wb_serial_q) || (commit_valid && commit_serial);

    wire ex_is_ctrl     = ex2_branch || (ex_inst[6:0] == 7'h63) || (ex_inst[6:0] == 7'h6f) ||
                          (ex_inst[6:0] == 7'h67);
    wire ex_is_cond     = ex2_branch || (ex_inst[6:0] == 7'h63);
    wire ex_rd_link     = (ex_rd == 5'd1) || (ex_rd == 5'd5);
    wire ex_rs1_link    = (ex_inst[19:15] == 5'd1) || (ex_inst[19:15] == 5'd5);
    wire ex_is_call     = ((ex_inst[6:0] == 7'h6f) || (ex_inst[6:0] == 7'h67)) && ex_rd_link;
    wire ex_is_ret      = (ex_inst[6:0] == 7'h67) && !ex_rd_link && ex_rs1_link;

    wire ex_fence         = (ex_inst[6:0] == 7'h0f);
    wire ex_amo_is_lr     = ex_amo && (ex_inst[31:27] == 5'b00010);
    wire ex_amo_is_sc     = ex_amo && (ex_inst[31:27] == 5'b00011);
    // The cache is already idle during its registered completion pulse.
    // Drop the request immediately, before fence_done captures the pulse.
    wire dcache_flush_req = ex_valid && ex_fence && !ex_exception &&
                            !dcache_flush_done && !fence_done;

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
                              lsu_req_ready && (lsu_resp_valid || fast_hit);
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
`ifdef EXN_VECTOR
    wire v_busy;
`else
    wire v_busy = 0;
`endif
    wire mem_trap_take      = !v_busy && mem_page_fault && !mr_valid && !wb_valid && !commit_valid && !fetch_pending;

    wire mem_transfer       = mem_valid && !mem_page_fault &&
                              ((mem_phase == MEM_DONE) || mem_sc_fail_now ||
                               mem_lsu_hit_now || mem_lsu_wait_done || mem_amo_wr_done);
    wire mem_ready          = !mem_valid || mem_transfer;

`ifdef EXN_VECTOR
    wire [1:0] v_round;
    wire v_sat;
    wire v_legal, v_done, v_req, v_wait, v_store, v_enabled;
    wire [7:0] v_vl;
    wire [3:0] v_fault, v_strb;
    wire [6:0] v_index, v_start;
    wire [31:0] v_result;
    wire v_suppress;
    wire [31:0] v_type, v_addr, v_wdata;
    wire [2:0] v_size;
`else
    wire v_legal = 0, v_done = 0, v_req = 0, v_wait = 0, v_store = 0;
    wire [7:0] v_vl = 0;
    wire [31:0] v_result = 0;
    wire v_suppress = 0;
    wire [3:0] v_fault = 0, v_strb = 0;
    wire [31:0] v_addr = 0, v_wdata = 0;
    wire [2:0] v_size = 0;
`endif
    wire v_store_fire = v_req && v_store && lsu_req_ready;
    wire ex_mul = ex_mext && !ex_inst[14];
    wire ex_div = ex_mext &&  ex_inst[14];
    wire div_start = ex_valid && ex_div && !ex_exception && !mem_page_fault && !div_started;
    wire ex_ready_value     = (!ex_vec || v_done) && (!ex_div || div_ready || div_done) && (!ex_fence || fence_done);
    wire ex_transfer        = ex_valid && !ex_exception && ex_ready_value && mem_ready &&
                              (!ex_serial || !fetch_pending);
    wire ex_actual_taken    = ex2_branch ? ex2_taken : ex_branch_taken || ex_jump;
    wire [31:0] ex_actual_target = ex2_branch ? ex2_result : ex_mret ? mepc_out :
                                   ex_sret ? sepc_out :
                                   ((ex_inst[6:0] == 7'h67) ? {ex_alu[31:1], 1'b0} : ex_alu);
    wire [31:0] ex_fallthrough   = ex_pc + (ex_is_rvc ? 32'd2 : 32'd4);
    wire [31:0] ctrl_fallthrough = ex2_branch ? ex2_pc + (ex2_rvc ? 32'd2 : 32'd4) : ex_fallthrough;
    wire ex_mispredict = (ex_actual_taken != (ex2_branch ? ex2_pred : ex_pred_taken)) ||
                         (ex_actual_taken && ex_actual_target != (ex2_branch ? ex2_target : ex_pred_target));
    wire redirect           = ex_transfer && ex_mispredict;
    wire [31:0] redirect_pc = ex_actual_taken ? ex_actual_target : ctrl_fallthrough;

    // Optional Zba/Zbb uses the same issue, forwarding and retirement
    // controls as ordinary OP and OP-IMM instructions in either slot.
    wire [31:0] ex2_a = late3 ? mr_result : ex2_a_q;
    wire [31:0] ex2_b = late4 ? mr_result : ex2_b_q;
    wire [31:0] lane2_basic;
`ifdef EXN_ZBA_ZBB
    wire zb_id, zb_id2, zb_ex, zb_ex2;
    wire [31:0] zb_data, zb_data2;
    /* verilator lint_off PINCONNECTEMPTY */
    exn_bitmanip zb_check0(.opcode(id_inst[6:0]), .upper(id_inst[31:20]), .funct3(id_inst[14:12]),
        .a(32'd0), .b(32'd0), .valid(zb_id), .result());
    exn_bitmanip zb_check1(.opcode(id2_inst[6:0]), .upper(id2_inst[31:20]), .funct3(id2_inst[14:12]),
        .a(32'd0), .b(32'd0), .valid(zb_id2), .result());
    /* verilator lint_on PINCONNECTEMPTY */
    exn_bitmanip zb_alu0(.opcode(ex_inst[6:0]), .upper(ex_inst[31:20]), .funct3(ex_inst[14:12]),
        .a(ex_rs1), .b(ex_rs2), .valid(zb_ex), .result(zb_data));
    exn_bitmanip zb_alu1(.opcode(ex2_inst[6:0]), .upper(ex2_inst[31:20]), .funct3(ex2_inst[14:12]),
        .a(ex2_a), .b(ex2_b), .valid(zb_ex2), .result(zb_data2));
    assign ex2_result = zb_ex2 ? zb_data2 : lane2_basic;
`else
    wire zb_id = 0, zb_id2 = 0, zb_ex = 0;
    wire [31:0] zb_data = 0;
    assign ex2_result = lane2_basic;
`endif

    // Alignment & exception checks (IALIGN=16 with RV32C: 2-byte targets are legal)
    wire [1:0] ex_addr_low      = ex_op1[1:0] + ex_imm[1:0];
    wire       csr_write_intent = (ex_csrop == 2'b01) || (ex_inst[19:15] != 5'd0);
    wire       ex_inst_pf       = (ex_fault == 2'b01);
    wire       ex_priv_illegal  = (ex_mret && (cur_priv != 2'b11)) ||
                                  (ex_sret && ((cur_priv == 2'b00) || ((cur_priv == 2'b01) && mstatus_tsr))) ||
                                  (ex_sfence_vma && ((cur_priv == 2'b00) || ((cur_priv == 2'b01) && mstatus_tvm))) ||
                                  (ex_wfi && ((cur_priv == 2'b00) || ((cur_priv == 2'b01) && mstatus_tw)));
    wire       ex_illegal       = !ex_inst_pf && (
                                    ex_rvc_illegal || !(legal_encoding(ex_inst) || zb_ex || (v_legal && ex_fault == 0)) || ex_priv_illegal ||
                                    (ex_csr && (!csr_valid ||
                                     ((ex_inst[31:30] == 2'b11) && csr_write_intent)))
                                  );
    wire       ex_bad_data      = !ex_inst_pf && !ex_illegal && (
                                    ((ex_read || ex_write) &&
                                      ((((ex_size == 3'd1) || (ex_size == 3'd5)) && ex_addr_low[0]) ||
                                       ((ex_size == 3'd2) && (ex_addr_low != 2'b00)))) ||
                                    (ex_amo && (ex_rs1[1:0] != 2'b00))
                                  );
    assign ex_exception = (|v_fault) || ex_inst_pf || ex_illegal || ex_bad_data || ex_ecall;
    wire [31:0] ecall_cause     = (cur_priv == 2'b11) ? 32'd11 :
                                  (cur_priv == 2'b01) ? 32'd9 : 32'd8;
    wire [31:0] exception_cause = |v_fault ? {28'b0,v_fault} : ex_inst_pf    ? 32'd12 :
                                  ex_illegal    ? 32'd2 :
                                  ex_bad_data   ? ((ex_write || (ex_amo && !ex_amo_is_lr)) ? 32'd6 : 32'd4) :
                                                  ecall_cause;
    wire [31:0] exception_tval  = |v_fault ? v_addr : ex_inst_pf    ? ex_fault_addr :
                                  ex_illegal    ? ex_raw_inst :
                                  ex_bad_data   ? ex_alu : 32'b0;

    wire ex_trap_take = !v_busy && ex_valid && ex_exception && !mem_valid && !mr_valid && !wb_valid && !commit_valid && !fetch_pending;
    wire any_exc_take = mem_trap_take || ex_trap_take;
    wire [31:0] eff_exc_cause = mem_trap_take ? mem_pf_cause : exception_cause;
    wire [31:0] eff_exc_tval  = mem_trap_take ? mem_addr     : exception_tval;
    wire [31:0] eff_trap_epc  = irq_take      ? fetch_issue_pc :
                                mem_trap_take ? mem_pc : ex_pc;
    wire fence_flush  = ex_transfer && (ex_inst[6:0] == 7'h0f) && (ex_inst[14:12] == 3'b001);
    wire tlb_flush    = ex_transfer && (ex_sfence_vma ||
                         (ex_csr && csr_write_intent && (ex_inst[31:20] == 12'h180)));
    assign irq_take   = !v_busy && irq_pending && !fetch_pending && !id_valid &&
                        !ex_valid && !mem_valid && !mr_valid && !wb_valid && !commit_valid;

    // Stage-indexed scoreboard. The pipeline registers hold the tags, so a
    // stall or kill also holds or kills its reservation. Youngest writer wins
    // even when unavailable. Within a pair, RAW and WAW both block pairing.
    localparam [2:0] SRC_RF = 0, SRC_EX = 1, SRC_MEM = 2, SRC_MR = 3,
                     SRC_LATE = 4, SRC_WAIT = 5, SRC_EX2 = 6, SRC_MEM2 = 7;
    wire ex_bypass = !v_scalar && !ex_exception && !ex_read && !ex_amo && !ex_mul && ex_ready_value;
    // A late producer must be guaranteed to own MR on the next edge.
    wire [2:0] mem_source = !mem_transfer ? SRC_WAIT :
                            (mem_mul || mem_phase != MEM_DONE) ? SRC_LATE : SRC_MEM;

    wire [4:0] ex_tag  = ex_valid && (ex_regwrite || v_scalar) ? ex_rd  : 5'd0;
    wire [4:0] mem_tag = mem_valid && mem_regwrite ? mem_rd : 5'd0;
    wire [4:0] wb_tag = wb_valid && wb_regwrite ? wb_rd : 0;
    wire [4:0] wb2_tag = wb2_valid ? wb2_rd : 0;
    wire [4:0] mr_tag  = mr_valid  && mr_regwrite  ? mr_rd  : 5'd0;
    wire [2:0] ex_source = ex_bypass ? SRC_EX : SRC_WAIT;
    wire [4:0] ex2_tag = ex2_valid ? ex2_rd : 5'd0;
    wire [4:0] mem2_tag = mem2_valid ? mem2_rd : 5'd0;
    wire [4:0] mr2_tag = mr2_valid ? mr2_rd : 5'd0;
    wire [4:0] rs3 = id2_inst[19:15], rs4 = id2_inst[24:20];
    wire [6:0] op1 = id_inst[6:0], op2 = id2_inst[6:0];
    wire [4:0] read_tag [0:3];
    assign read_tag[0] = id_uses_rs1 ? id_rs1_idx : 0;
    assign read_tag[1] = id_uses_rs2 ? id_rs2_idx : 0;
    assign read_tag[2] = use3 ? rs3 : 0;
    assign read_tag[3] = use4 ? rs4 : 0;
    wire [31:0] rf_value [0:3];
    assign rf_value[0] = rf_rs1;
    assign rf_value[1] = rf_rs2;
    assign rf_value[2] = rf3;
    assign rf_value[3] = rf4;
    wire [2:0] src [0:3];
    wire [31:0] operand [0:3];
    genvar port;
    generate for (port=0; port<4; port=port+1) begin : forwarding
        wire [4:0] tag = read_tag[port];
        assign src[port] = tag == 0 ? SRC_RF :
                           tag == ex2_tag ? SRC_EX2 : tag == ex_tag ? ex_source :
                           tag == mem2_tag ? SRC_MEM2 : tag == mem_tag ? mem_source :
                           tag == mr2_tag || tag == mr_tag ? SRC_MR : SRC_RF;
        assign operand[port] = src[port] == SRC_EX2 ? ex2_result :
                               src[port] == SRC_EX ? ex_result :
                               src[port] == SRC_MEM2 ? mem2_result :
                               src[port] == SRC_MEM ? mem_result :
                               src[port] == SRC_MR ? (tag == mr2_tag ? mr2_result : mr_result) :
                               tag != 0 && tag == wb2_tag ? wb2_result :
                               tag != 0 && tag == wb_tag ? wb_result : rf_value[port];
    end endgenerate
    wire [2:0] src1 = src[0], src2 = src[1];
    assign id_rs1_value = operand[0];
    assign id_rs2_value = operand[1];
    wire data_stall = (src1 == SRC_WAIT) || (src2 == SRC_WAIT);
    wire id_advance    = id_valid && (!ex_valid || ex_transfer) &&
                         !data_stall && !serial_busy && !redirect &&
                         (!id_serial || (!v_busy && !ex_valid && !mem_valid && !mr_valid && !wb_valid && !commit_valid));
    // A predicted fall-through branch may lead a simple ALU operation.
    // Resolve at most one branch per pair, and annul its tail on a redirect.
    wire leading_branch = op1 == 7'h63;
    wire ex2_transfer = ex_transfer && ex2_valid && (ex2_branch || !redirect);
    // Invalid encodings, traps, jumps, atomics, DIV and serial instructions go solo.
    wire older_ok = (leading_branch && op2 != 7'h63) || op1 == 7'h37 || op1 == 7'h17 || op1 == 7'h13 ||
                    op1 == 7'h03 || op1 == 7'h23 ||
                    (op1 == 7'h33 && !(id_inst[31:25] == 1 && id_inst[14]));
    wire younger_ok = op2 == 7'h37 || op2 == 7'h17 || op2 == 7'h13 || op2 == 7'h63 ||
                      (op2 == 7'h33 && id2_inst[31:25] != 1);
    wire [4:0] dst1 = (op1 == 7'h23 || leading_branch) ? 0 : id_inst[11:7];
    wire [4:0] dst2 = op2 == 7'h63 ? 0 : id2_inst[11:7];
    wire conflict = dst1 != 0 && (dst1 == read_tag[2] || dst1 == read_tag[3] || dst1 == dst2);
    wire issue2 = (DUAL_ISSUE != 0) && id_advance && id2_valid && older_ok && younger_ok &&
                  !id_pred_taken && (!id2_pred || op2 == 7'h63) &&
                  !id_rvc_illegal && id_fault == 0 && (id_legal || zb_id) &&
                  (id2_legal || zb_id2) && !conflict &&
                  src[2] != SRC_WAIT && src[3] != SRC_WAIT;
    wire serial_enter   = id_advance && id_serial;
    wire redirect_any   = serial_enter || redirect || irq_take || any_exc_take;
    wire [31:0] ext_redirect_pc = any_exc_take ? trap_target_out :
                                  irq_take     ? trap_target_out :
                                  redirect     ? redirect_pc :
                                                 (id_pc + (id_is_rvc ? 32'd2 : 32'd4));

    wire if_hold_fetch  = (id_valid && id_serial) || serial_busy || irq_pending ||
                          mem_page_fault || (ex_valid && ex_exception);
    // Compact the two decoded entries, then refill one or both vacancies.
    wire keep0 = id_valid && !id_advance;
    wire keep1 = id2_valid && !issue2;
    wire room_two = !keep0 && !keep1;
    wire dispatch = pd_valid && !if_hold_fetch && !redirect_any && !(keep0 && keep1) &&
                    (room_two || (pd_fault == 0 && !pd_rvc_illegal));
    wire dispatch_two = dispatch && room_two && pd2_valid;
    // Compact PD independently of ID. A fault must own slot zero in both.
    wire pd_keep0 = pd_valid && !dispatch;
    wire pd_keep1 = pd2_valid && !dispatch_two;
    wire pd_empty = !pd_keep0 && !pd_keep1;
    wire refill = fetch_out_valid && !redirect_any && !if_hold_fetch &&
                  !(pd_keep0 && pd_keep1) &&
                  (pd_empty || (fetch_out_fault == 0 && !fetch_out_rvc_illegal));
    wire refill_two = refill && pd_empty && fetch2_valid;

    assign ex_op1    = ex_srca ? ex_rs1 : ex_pc;
    assign ex_op2    = ex_srcb ? ex_imm : ex_rs2;
    assign ex_result = zb_ex            ? zb_data :
                       ex_div           ? div_result :
                       (ex_mux == 2'b10) ? ex_fallthrough :
                       (ex_mux == 2'b11) ? csr_rdata : ex_alu;
    assign debug_pc  = fetch_issue_pc;

    // MR aligns the synchronous hit or the saved refill/MMIO response.
    wire [31:0] returned_word = mr_fast ? fast_data : mr_data;
    wire [31:0] shifted_load = returned_word >> ({3'b000, mr_offset} << 3);
    wire [31:0] load_result  = (mr_size == 3'b000) ? {{24{shifted_load[7]}},  shifted_load[7:0]} :
                               (mr_size == 3'b001) ? {{16{shifted_load[15]}}, shifted_load[15:0]} :
                               (mr_size == 3'b010) ? shifted_load :
                               (mr_size == 3'b100) ? {24'b0, shifted_load[7:0]} :
                               (mr_size == 3'b101) ? {16'b0, shifted_load[15:0]} : 32'b0;
    assign mr_result = mul_done ? mul_result : mr_load ? load_result : mr_data;
    assign store_data = mem_rs2 << ({3'b000, mem_addr[1:0]} << 3);
    assign store_mask = (mem_size == 3'b000) ? (4'b0001 << mem_addr[1:0]) :
                               (mem_size == 3'b001) ? (4'b0011 << mem_addr[1:0]) : 4'b1111;
    wire [2:0]  access_size  = ((mem_size == 3'b000) || (mem_size == 3'b100)) ? 3'd0 :
                               ((mem_size == 3'b001) || (mem_size == 3'b101)) ? 3'd1 : 3'd2;

    wire [31:0] mem_return = mem_sc_fail_now ? 32'd1 :
                                (mem_is_sc && (mem_lsu_hit_now || mem_lsu_wait_done)) ? 32'd0 :
                                (mem_read && (mem_lsu_hit_now || mem_lsu_wait_done))  ? lsu_rdata :
                                mem_result;

    wire store_commit_pulse = mem_valid && (
                                ((mem_phase == MEM_REQ) && mem_write && (!mem_is_sc || sc_reserved) && lsu_req_ready) ||
                                ((mem_phase == MEM_AMO_WR_REQ) && lsu_req_ready)
                              );

    // The auxiliary lane has no memory or system side effects.
    wire [31:0] ex2_imm;
    wire [3:0] ctrl2;
    wire src_a2, src_b2;
    exn_imm_gen imm2(.inst(ex2_inst), .imm_out(ex2_imm));
    /* verilator lint_off PINCONNECTEMPTY */
    exn_decoder decode2(
        .inst(ex2_inst), .alu_ctrl(ctrl2), .alu_src_a(src_a2), .alu_src_b(src_b2),
        .do_jump(), .reg_write(), .mem_read(), .mem_write(), .mem_size(), .branch_op(),
        .wb_sel(), .is_csr(), .csr_op(), .is_m_ext(), .is_amo(), .is_mret(), .is_sret(),
        .is_sfence_vma(), .is_wfi(), .is_ecall()
    );
    /* verilator lint_on PINCONNECTEMPTY */
    exn_alu alu2(.src_a(src_a2 ? ex2_a : ex2_pc), .src_b(src_b2 ? ex2_imm : ex2_b),
                 .alu_ctrl(ctrl2), .funct3(ex2_inst[14:12]), .is_m_ext(1'b0), .alu_out(lane2_basic));
    exn_branch branch2(.rs1_val(ex2_a), .rs2_val(ex2_b),
                       .funct3(ex2_inst[14:12]), .taken(ex2_taken));

    always @(posedge clk) begin
        if (rst) begin
            id_valid       <= 1'b0;
            id2_valid <= 0; ex2_valid <= 0; mem2_valid <= 0; mr2_valid <= 0;
            late3 <= 0; late4 <= 0;
            commit_valid <= 0; commit2_valid <= 0;
            retire2_valid <= 0; retire2_wen <= 0;
            retire2_pc <= 0; retire2_inst <= 0; retire2_rd <= 0; retire2_wdata <= 0;
            ex_valid       <= 1'b0;
            mem_valid      <= 1'b0;
            mr_valid       <= 1'b0;
            wb_valid <= 0; wb2_valid <= 0;
            mr_load <= 0; mr_fast <= 0; mr_size <= 0; mr_offset <= 0;
            id_pc          <= 32'b0; id_inst <= 32'b0; id_raw_inst <= 32'b0;
            id_is_rvc      <= 1'b0;  id_rvc_illegal <= 1'b0;
            id_pred_taken  <= 1'b0;  id_pred_target <= 32'b0;
            id_fault       <= 2'b00; id_fault_addr <= 32'b0;
            ex_pc          <= 32'b0; ex_inst <= 32'b0; ex_raw_inst <= 32'b0;
            ex_rs1_q       <= 32'b0; ex_rs2_q <= 32'b0;
            ex_late1       <= 1'b0; ex_late2 <= 1'b0;
            mem_mul        <= 1'b0;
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
            mr_pc          <= 32'b0; mr_inst <= 32'b0; mr_data <= 32'b0; mr_rd <= 5'd0;
            mr_regwrite    <= 1'b0;  mr_serial_q <= 1'b0; mr_ebreak_q <= 1'b0;
            retire_valid   <= 1'b0;  retire_ebreak <= 1'b0;
            retire_pc      <= 32'b0; retire_inst <= 32'b0;
            retire_wen     <= 1'b0;  retire_rd <= 5'd0; retire_wdata <= 32'b0;
            retire_trap    <= 1'b0;  retire_irq <= 1'b0;
            retire_trap_pc <= 32'b0; retire_trap_cause <= 32'b0;
            bus_fault      <= 1'b0;
            perf_branch_resolved <= 1'b0; perf_branch_mispred <= 1'b0;
            div_started <= 1'b0;  div_ready <= 1'b0;
            fence_done     <= 1'b0;
            lr_valid       <= 1'b0;  lr_addr <= 30'b0;
        end else begin
            // WB captures the formatted results and supplies both bypass ports.
            wb_valid <= mr_valid;
            wb2_valid <= mr2_valid;
            if (mr_valid) begin
                wb_pc <= mr_pc;
                wb_inst <= mr_inst;
                wb_result <= mr_result;
                wb_rd <= mr_rd;
                wb_regwrite <= mr_regwrite;
                wb_serial_q <= mr_serial_q;
                wb_ebreak_q <= mr_ebreak_q;
            end
            if (mr2_valid) begin
                wb2_pc <= mr2_pc;
                wb2_inst <= mr2_inst;
                wb2_result <= mr2_result;
                wb2_rd <= mr2_rd;
            end
            commit_valid <= wb_valid;
            commit2_valid <= wb2_valid;
            if (wb_valid) begin
                commit_pc <= wb_pc;
                commit_inst <= wb_inst;
                commit_data <= wb_result;
                commit_rd <= wb_rd;
                commit_write <= wb_regwrite && wb_rd != 0;
                commit_serial <= wb_serial_q;
                commit_ebreak <= wb_ebreak_q;
            end
            if (wb2_valid) begin
                commit2_pc <= wb2_pc;
                commit2_inst <= wb2_inst;
                commit2_rd <= wb2_rd;
                commit2_data <= wb2_result;
            end
            retire_valid <= commit_valid;
            retire_ebreak <= commit_valid && commit_ebreak;
            retire_wen <= commit_valid && commit_write;
            retire_pc <= commit_pc;
            retire_inst <= commit_inst;
            retire_rd <= commit_rd;
            retire_wdata <= commit_data;
            retire2_valid <= commit2_valid;
            retire2_wen <= commit2_valid && commit2_rd != 0;
            retire2_pc <= commit2_pc;
            retire2_inst <= commit2_inst;
            retire2_rd <= commit2_rd;
            retire2_wdata <= commit2_data;
            retire_trap <= any_exc_take || irq_take;
            retire_irq  <= irq_take;
            if (any_exc_take || irq_take) begin
                retire_trap_pc    <= eff_trap_epc;
                retire_trap_cause <= trap_cause_out;
            end
            perf_branch_resolved <= ex_transfer && ex_is_ctrl;
            perf_branch_mispred  <= ex_transfer && ex_is_ctrl && ex_mispredict;

            if (dc_tail_error || (ex_valid && ex_fault == 2'b10))
                bus_fault <= 1'b1;

            // LR/SC reservation tracking
            if (v_store_fire || any_exc_take || irq_take || (ex_transfer && (ex_mret || ex_sret))) begin
                lr_valid <= 1'b0;
            end else if (mem_valid && mem_is_lr && (mem_lsu_hit_now || mem_lsu_wait_done)) begin
                lr_valid <= 1'b1;
                lr_addr  <= mem_addr[31:2];
            end else if (mem_valid && mem_is_sc && (mem_sc_fail_now || mem_lsu_hit_now || mem_lsu_wait_done)) begin
                lr_valid <= 1'b0;
            end else if (store_commit_pulse && lr_valid && (mem_addr[31:2] == lr_addr)) begin
                lr_valid <= 1'b0;
            end

            // Keep the late operand if EX stays occupied after MR moves on.
            ex_late1 <= id_advance && (src1 == SRC_LATE);
            ex_late2 <= id_advance && (src2 == SRC_LATE);
            if (ex_late1) ex_rs1_q <= mr_result;
            if (ex_late2) ex_rs2_q <= mr_result;

            mr2_valid <= mem_transfer && mem2_valid;
            if (mem_transfer && mem2_valid) begin
                mr2_pc <= mem2_pc;
                mr2_inst <= mem2_inst;
                mr2_result <= mem2_result;
                mr2_rd <= mem2_rd;
            end
            if (mem_trap_take) mem2_valid <= 0;
            else if (mem_ready) begin
                mem2_valid <= ex2_transfer;
                if (ex2_transfer) begin
                    mem2_pc <= ex2_pc;
                    mem2_inst <= ex2_raw;
                    mem2_result <= ex2_result;
                    mem2_rd <= ex2_rd;
                end
            end
            late3 <= issue2 && src[2] == SRC_LATE;
            late4 <= issue2 && src[3] == SRC_LATE;
            if (late3) ex2_a_q <= mr_result;
            if (late4) ex2_b_q <= mr_result;
            if (mem_trap_take || ex_trap_take) ex2_valid <= 0;
            else if (!ex_valid || ex_transfer) begin
                ex2_valid <= issue2;
                if (issue2) begin
                    ex2_pc <= id2_pc;
                    ex2_inst <= id2_inst;
                    ex2_raw <= id2_raw;
                    ex2_rvc <= id2_rvc;
                    ex2_pred <= id2_pred;
                    ex2_target <= id2_target;
                    ex2_a_q <= operand[2];
                    ex2_b_q <= operand[3];
                end
            end

            mr_valid <= mem_transfer;
            if (mem_transfer) begin
                mr_pc       <= mem_pc;
                mr_inst     <= mem_inst;
                mr_data     <= mem_return;
                mr_load     <= mem_read;
                mr_fast     <= fast_hit;
                mr_offset   <= mem_addr[1:0];
                mr_size     <= mem_size;
                mr_rd       <= mem_rd;
                mr_regwrite <= mem_regwrite;
                mr_serial_q <= mem_serial_q;
                mr_ebreak_q <= mem_ebreak_q;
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
                mem_mul   <= ex_transfer && ex_mul;
                if (ex_transfer) begin
                    mem_pc       <= ex_pc;
                    mem_inst     <= ex_raw_inst;
                    mem_addr     <= ex_alu;
                    mem_result   <= v_cfg ? {24'b0,v_vl} : v_scalar ? v_result :
                                    (ex_write || ex_amo_is_sc) ? ex_rs2 : ex_result;
                    mem_amo_src2 <= ex_rs2;
                    mem_amo_op   <= ex_inst[31:27];
                    mem_rd       <= ex_rd;
                    mem_regwrite <= ex_regwrite || v_scalar;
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

            if (div_start) div_started <= 1'b1;
            if (ex_valid && ex_div && div_done) div_ready <= 1'b1;
            if (ex_valid && ex_fence && dcache_flush_done) fence_done <= 1'b1;
            if (mem_trap_take) begin
                ex_valid       <= 1'b0;
                div_started    <= 1'b0;
                div_ready      <= 1'b0;
                fence_done     <= 1'b0;
            end else if (!ex_valid || ex_transfer || ex_trap_take) begin
                ex_valid       <= id_advance;
                div_started    <= 1'b0;
                div_ready      <= 1'b0;
                fence_done     <= 1'b0;
                if (id_advance) begin
                    ex_pc          <= id_pc;
                    ex_inst        <= id_inst;
                    ex_raw_inst    <= id_raw_inst;
                    ex_is_rvc      <= id_is_rvc;
                    ex_rvc_illegal <= id_rvc_illegal;
                    ex_rs1_q       <= id_rs1_value;
                    ex_rs2_q       <= id_rs2_value;
                    ex_pred_taken  <= id_pred_taken;
                    ex_pred_target <= id_pred_target;
                    ex_fault       <= id_fault;
                    ex_fault_addr  <= id_fault_addr;
                end
            end

            id_valid <= !redirect_any && (keep0 || keep1 || dispatch);
            id2_valid <= !redirect_any && ((keep0 && keep1) || (dispatch && !room_two) || dispatch_two);
            if (!keep0 && keep1) begin
                id_pc <= id2_pc;
                id_inst <= id2_inst;
                {id_legal, id_serial, id_uses_rs1, id_uses_rs2} <= {id2_legal, id2_serial, use3, use4};
                id_raw_inst <= id2_raw;
                id_is_rvc <= id2_rvc;
                id_pred_taken <= id2_pred;
                id_pred_target <= id2_target;
                id_fault <= 0;
                id_rvc_illegal <= 0;
                id_fault_addr <= id2_pc;
            end else if (dispatch && room_two) begin
                id_pc <= pd_pc;
                id_inst <= pd_inst;
                {id_legal, id_serial, id_uses_rs1, id_uses_rs2} <= pd_info;
                id_raw_inst <= pd_raw_inst;
                id_is_rvc <= pd_is_rvc;
                id_rvc_illegal <= pd_rvc_illegal;
                id_pred_taken <= pd_pred_taken;
                id_pred_target <= pd_pred_target;
                id_fault <= pd_fault;
                id_fault_addr <= pd_fault_addr;
            end
            if (dispatch_two) begin
                id2_pc <= pd2_pc;
                id2_inst <= pd2_inst;
                {id2_legal, id2_serial, use3, use4} <= pd2_info;
                id2_raw <= pd2_raw;
                id2_rvc <= pd2_rvc;
                id2_pred <= pd2_pred;
                id2_target <= pd2_target;
            end else if (dispatch && !room_two) begin
                id2_pc <= pd_pc;
                id2_inst <= pd_inst;
                {id2_legal, id2_serial, use3, use4} <= pd_info;
                id2_raw <= pd_raw_inst;
                id2_rvc <= pd_is_rvc;
                id2_pred <= pd_pred_taken;
                id2_target <= pd_pred_target;
            end
        end
    end

    // Two fall-through slots absorb backpressure from PD. Fetch consumption
    // depends on registered credits, never on this cycle's LSU hit or pairing.
    // Fault metadata stays in slot zero, including a split instruction's tval.
    wire live_fetch_out_valid, live_fetch_out_is_rvc, live_fetch_out_rvc_illegal;
    wire live_fetch_out_pred_taken, live_fetch2_valid, live_fetch2_rvc;
    wire [31:0] live_fetch_out_pc, live_fetch_out_inst, live_fetch_out_raw_inst;
    wire [31:0] live_fetch_out_pred_target, live_fetch_out_fault_addr, fetch_head_pc;
    wire [31:0] live_fetch2_inst, live_fetch2_raw;
    wire [1:0] live_fetch_out_fault;
    wire fetch_accept = !spill1_valid &&
                        (!spill0_valid || (!live_fetch_out_rvc_illegal && live_fetch_out_fault == 0));
    wire live0 = live_fetch_out_valid && fetch_accept;
    wire live1 = live0 && !spill0_valid && live_fetch2_valid;
    wire [129:0] first = {live_fetch_out_pc, live_fetch_out_inst, live_fetch_out_raw_inst,
                          live_fetch_out_is_rvc, live_fetch_out_pred_taken, live_fetch_out_pred_target};
    wire [129:0] second = {{bpu2_pc,1'b0}, live_fetch2_inst, live_fetch2_raw,
                           live_fetch2_rvc, bpu2_taken, bpu2_target};
    wire [129:0] head = spill0_valid ? spill0 : first;
    wire [129:0] tail = spill1_valid ? spill1 : spill0_valid ? first : second;
    wire [34:0] fault_info = spill0_valid ? spill_fault :
                            {live_fetch_out_rvc_illegal, live_fetch_out_fault, live_fetch_out_fault_addr};
    assign fetch_out_valid = spill0_valid || live0;
    assign fetch2_valid = spill1_valid || (spill0_valid && live0) || live1;
    // Interrupt entry discards speculative PD entries and resumes at the oldest.
    assign fetch_issue_pc = pd_valid ? pd_pc : spill0_valid ? fetch_out_pc : fetch_head_pc;
    assign {fetch_out_pc, fetch_out_inst, fetch_out_raw_inst, fetch_out_is_rvc,
            fetch_out_pred_taken, fetch_out_pred_target} = head;
    assign {fetch_out_rvc_illegal, fetch_out_fault, fetch_out_fault_addr} = fault_info;
    assign {fetch2_pc, fetch2_inst, fetch2_raw, fetch2_rvc, fetch2_pred, fetch2_target} = tail;

    always @(posedge clk) begin
        if (rst || redirect_any) begin
            pd_valid <= 0;
            pd2_valid <= 0;
            spill0_valid <= 0;
            spill1_valid <= 0;
        end else begin
            pd_valid <= pd_keep0 || pd_keep1 || refill;
            pd2_valid <= (pd_keep0 && pd_keep1) || (refill && !pd_empty) || refill_two;
            if (!pd_keep0 && pd_keep1) begin
                pd_first <= pd_second;
                pd_fault_info <= 0;
            end else if (pd_empty && refill) begin
                pd_first <= {fetch_out_pc, fetch_out_inst, fetch_out_raw_inst,
                             fetch_out_is_rvc, fetch_out_pred_taken, fetch_out_pred_target};
                pd_fault_info <= {fetch_out_rvc_illegal, fetch_out_fault, fetch_out_fault_addr};
            end
            if (refill_two)
                pd_second <= {fetch2_pc, fetch2_inst, fetch2_raw, fetch2_rvc, fetch2_pred, fetch2_target};
            else if (refill && !pd_empty) pd_second <= head;

            spill0_valid <= refill ? (fetch2_valid && !refill_two) : fetch_out_valid;
            spill1_valid <= !refill && fetch2_valid;
            if (refill && fetch2_valid && !refill_two) begin
                spill0 <= tail;
                spill_fault <= 0;
            end else if (!refill && live0 && !spill0_valid) begin
                spill0 <= first;
                spill_fault <= fault_info;
            end
            if (!refill && fetch2_valid) spill1 <= tail;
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
        .out2_ready      (!spill0_valid),
        .out2_valid      (live_fetch2_valid),
        .out2_inst       (live_fetch2_inst),
        .out2_raw_inst   (live_fetch2_raw),
        .out2_is_rvc     (live_fetch2_rvc),
        .bpu2_pc_hw      (bpu2_pc),
        .bpu2_taken      (bpu2_taken),
        .bpu2_target     (bpu2_target),
        .ic_next_word    (ic_next_word),
        .ic_wide         (ic_wide),
        .out_valid       (live_fetch_out_valid),
        .out_ready       (fetch_accept),
        .out_pc          (live_fetch_out_pc),
        .out_inst        (live_fetch_out_inst),
        .out_raw_inst    (live_fetch_out_raw_inst),
        .out_is_rvc      (live_fetch_out_is_rvc),
        .out_rvc_illegal (live_fetch_out_rvc_illegal),
        .out_pred_taken  (live_fetch_out_pred_taken),
        .out_pred_target (live_fetch_out_pred_target),
        .out_fault       (live_fetch_out_fault),
        .out_fault_addr  (live_fetch_out_fault_addr),
        .ic_pending_out  (fetch_pending),
        .issue_pc_out    (fetch_head_pc)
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
        .waddr    (commit_rd),
        .wdata    (commit_data),
        .wen      (commit_valid && commit_write),
        .waddr2   (commit2_rd),
        .wdata2   (commit2_data),
        .wen2     (commit2_valid && commit2_rd != 0),
        .raddr3   (rs3), .raddr4(rs4),
        .rdata3   (rf3), .rdata4(rf4),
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

    // Launch only on EX acceptance. A multiply always crosses MEM in one
    // cycle (MEM_DONE), so its result cannot overtake a stalled load or trap.
    exn_mul_pipe #(.REGISTER_OUTPUT(0)) u_mul_pipe (
        .clk       (clk),
        .rst       (rst),
        .flush     (mem_trap_take),
        .start     (ex_transfer && ex_mul),
        .operand_a (ex_rs1),
        .operand_b (ex_rs2),
        .mul_op    (ex_inst[13:12]),
        .done      (mul_done),
        .result    (mul_result)
    );

    exn_div u_div (
        .clk       (clk),
        .rst       (rst),
        .flush     (mem_trap_take),
        .start     (div_start),
        .operand_a (ex_rs1),
        .operand_b (ex_rs2),
        .div_op    (ex_inst[13:12]),
        .done      (div_done),
        .result    (div_result)
    );

`ifdef EXN_VECTOR
    exn_vector u_vector (
        .clk(clk), .rst(rst), .valid(mem_ready && ex_valid && ex_vec && ex_fault == 0 && !ex_rvc_illegal),
        .finish(ex_transfer || ex_trap_take), .enabled(v_enabled),
        .inst(ex_inst), .rs1(ex_rs1), .rs2(ex_rs2),
        .vxrm(v_round), .saturated(v_sat),
        .vstart(v_start), .vl(v_vl), .vtype(v_type), .legal(v_legal),
        .scalar_result(v_result), .suppress_fault(v_suppress),
        .busy(v_busy), .pack_ok(dc_pa[31:28] == 4'h8),
        .done(v_done), .fault(v_fault), .index(v_index),
        .req(v_req), .waiting(v_wait), .store(v_store),
        .addr(v_addr), .wdata(v_wdata), .wstrb(v_strb), .size(v_size),
        .ready(lsu_req_ready), .response(lsu_resp_valid), .page_fault(mmu_lsu_pf),
        .error(lsu_resp), .rdata(lsu_rdata)
    );
`endif
    exn_csr u_csr (
`ifdef EXN_VECTOR
        .vector_round(v_round), .vector_sat(v_sat),
        .vector_vl(v_vl), .vector_type(v_type), .vector_enabled(v_enabled),
        .vector_start(v_start), .vector_restart(|v_fault ? v_index : 7'd0),
        .vector_update((ex_transfer && ex_vec) || (ex_trap_take && |v_fault)),
`endif
        .clk             (clk),
        .rst             (rst),
        .csr_addr        (ex_inst[31:20]),
        .csr_wdata       (ex_inst[14] ? {27'b0, ex_inst[19:15]} : ex_rs1),
        .csr_op          (ex_csrop),
        .csr_we          (ex_transfer && ex_csr && csr_write_intent),
        .is_mret         (ex_transfer && ex_mret),
        .is_sret         (ex_transfer && ex_sret),
        .retire_count    ({1'b0,commit_valid} + {1'b0,commit2_valid}),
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

    // A short leaf may reach fetch before its call reaches EX. Forward
    // the youngest waiting link without pushing speculative RAS state.
    function is_link;
        input [6:0] opcode;
        input [4:0] rd;
        begin
            is_link = (opcode == 7'h6f || opcode == 7'h67) && (rd == 1 || rd == 5);
        end
    endfunction
    wire id_call = id_valid && is_link(op1, id_inst[11:7]);
    wire id2_call = id2_valid && is_link(op2, id2_inst[11:7]);
    wire [30:0] pending_link = id2_call ? id2_pc[31:1] + (id2_rvc ? 31'd1 : 31'd2) :
                                          id_pc[31:1] + (id_is_rvc ? 31'd1 : 31'd2);

    exn_bpu #(
        .INDEX_BITS (8), .ADJACENT (1)
    ) u_bpu (
        .clk           (clk),
        .rst           (rst),
        .flush         (fence_flush || any_exc_take || irq_take || tlb_flush ||
                        (ex_transfer && (ex_mret || ex_sret))),
        .pred_inst     (live_fetch_out_inst),
        .pred2_inst    (live_fetch2_inst),
        .pred_pc_hw    (bpu_pred_pc_hw),
        .pred_taken    (bpu_pred_taken),
        .pred_target   (bpu_pred_target),
        .upd_valid     (ex_transfer && (ex_is_ctrl || ex_pred_taken)),
        .call_pending  (id_call || id2_call),
        .pending_link  (pending_link),
        .call_in_ex    (ex_valid && ex_is_call),
        .pred2_pc_hw   (bpu2_pc),
        .first_compressed(live_fetch_out_is_rvc),
        .pred2_taken   (bpu2_taken),
        .pred2_target  (bpu2_target),
        .upd_pc_hw     (ex2_branch ? ex2_pc[31:1] : ex_pc[31:1]),
        .upd_is_rvc    (ex2_branch ? ex2_rvc : ex_is_rvc),
        .upd_is_ctrl   (ex_is_ctrl),
        .upd_is_cond   (ex_is_cond),
        .upd_direct    (!ex2_branch && ex_inst[6:0] == 7'h6f),
        .upd_backward  (ex2_branch ? ex2_inst[31] : ex_inst[31]),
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
        .lsu_req_valid  (v_req || mem_dcache_req),
        .lsu_req_ready  (lsu_req_ready),
        .lsu_write      (v_req ? v_store : mem_dcache_write),
        .lsu_is_amo     (mem_valid && mem_amo_active),
        .lsu_busy_mem   (v_wait || mem_busy_dcache),
        .lsu_va         (v_req ? v_addr : mem_addr),
        .lsu_size       (v_req ? v_size : access_size),
        .lsu_wdata      (v_req ? v_wdata : mem_dcache_wdata),
        .lsu_wstrb      (v_req ? v_strb : mem_dcache_wstrb),
        .lsu_resp_valid (lsu_resp_valid),
        .lsu_rdata      (lsu_rdata),
        .lsu_resp       (lsu_resp),
        .lsu_page_fault (mmu_lsu_pf),
        .lsu_fault_ack  (v_suppress || mem_trap_take || (ex_trap_take && |v_fault)),
        .dc_req_valid   (dc_req_valid),
        .dc_from_lsu    (dc_from_lsu),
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
        .cpu_next_word   (ic_next_word),
        .cpu_wide        (ic_wide),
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
        .invalidate      (store_commit_pulse || v_store_fire),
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
        .fast_load         (!v_req && dc_from_lsu && mem_phase == MEM_REQ && mem_read && !mem_is_lr),
        .tail_error        (dc_tail_error),
        .fast_hit          (fast_hit),
        .fast_data         (fast_data),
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
        .invalidate_clean  (fence_flush),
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

    exn_axi_arbiter #(.L2_INDEX_BITS(L2_INDEX_BITS)) u_arbiter (
        .clk               (clk),
        .rst               (rst),
        .invalidate_l2     (fence_flush),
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
        .UART_TX_CYCLES(UART_TX_CYCLES),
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
