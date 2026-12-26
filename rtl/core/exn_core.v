module exn_core #(
    parameter [31:0] RESET_PC            = 32'h8000_0000,
    parameter        ICACHE_INDEX_BITS   = 4,
    parameter        ICACHE_BURST_ENABLE = 0,
    parameter        DCACHE_INDEX_BITS   = 4,
    parameter        ENABLE_CLINT        = 1,
    parameter [15:0] CLINT_BASE_HI       = 16'h0200
)(
    input         clk,
    input         rst,
    output [31:0] debug_pc,
    output [31:0] debug_a0,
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
    localparam [1:0] MEM_REQ = 2'd0, MEM_WAIT = 2'd1, MEM_DONE = 2'd2;

    reg [31:0] fetch_pc;
    reg        fetch_pending, fetch_drop;
    reg [31:0] if_pc, if_pred_target;
    reg        if_pred_taken;
    reg        id_valid, ex_valid, mem_valid, wb_valid;
    reg [31:0] id_pc, id_inst, id_pred_target;
    reg        id_pred_taken;
    reg [31:0] ex_pc, ex_inst, ex_rs1, ex_rs2, ex_pred_target;
    reg        ex_pred_taken;
    reg [31:0] mem_pc, mem_inst, mem_addr, mem_result;
    wire [31:0] mem_rs2 = mem_result;
    reg [4:0]  mem_rd, wb_rd;
    reg        mem_regwrite, mem_read, mem_write, mem_serial_q, mem_ebreak_q;
    reg [2:0]  mem_size;
    reg [1:0]  mem_phase;
    reg [31:0] wb_pc, wb_inst, wb_result;
    reg        wb_regwrite, wb_serial_q, wb_ebreak_q;
    reg        muldiv_started, muldiv_ready;
    reg        fence_done;

    wire [31:0] rf_rs1, rf_rs2, ex_imm;
    wire [31:0] ex_alu, ex_result, ex_op1, ex_op2;
    wire [31:0] csr_rdata, mepc_out, mtvec_out;
    wire [31:0] id_rs1_value, id_rs2_value;
    wire [31:0] ifu_rdata, lsu_rdata;
    wire [1:0]  ifu_resp, lsu_resp;
    wire        ifu_req_ready, ifu_resp_valid, lsu_req_ready, lsu_resp_valid;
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
    wire        ex_srca, ex_srcb, ex_csr, ex_mext, ex_mret, ex_ecall;
    wire [2:0]  ex_size, ex_branch;
    wire [3:0]  ex_aluctrl;
    wire [1:0]  ex_mux, ex_csrop;
    wire        ex_branch_taken, muldiv_done, csr_valid;
    wire [31:0] muldiv_result;
    wire        bpu_pred_taken;
    wire [31:0] bpu_pred_target;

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
                7'h33: legal_encoding = (inst[31:25] == 7'd0) || (inst[31:25] == 7'd1) ||
                                        ((inst[31:25] == 7'h20) &&
                                         ((inst[14:12] == 3'd0) || (inst[14:12] == 3'd5)));
                7'h13: legal_encoding = (inst[14:12] == 3'd1) ? (inst[31:25] == 7'd0) :
                                        (inst[14:12] == 3'd5) ?
                                        ((inst[31:25] == 7'd0) || (inst[31:25] == 7'h20)) : 1'b1;
                7'h0f: legal_encoding = (inst[14:12] == 3'd0) || (inst[14:12] == 3'd1);
                7'h73: legal_encoding = (inst[14:12] == 3'd0) ?
                                        ((inst == 32'h0000_0073) || (inst == 32'h0010_0073) ||
                                         (inst == 32'h3020_0073) || (inst == 32'h1050_0073)) :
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
                       (id_inst[6:0] == 7'h63) || (id_inst[6:0] == 7'h67) ||
                       ((id_inst[6:0] == 7'h73) && (id_inst[14:12] != 3'd0) && !id_inst[14]);
    wire id_uses_rs2 = (id_inst[6:0] == 7'h33) || (id_inst[6:0] == 7'h23) ||
                       (id_inst[6:0] == 7'h63);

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

    wire ex_fence       = (ex_inst[6:0] == 7'h0f);
    wire dcache_flush_req = ex_valid && ex_fence && !ex_exception && !fence_done;

    wire ex_ready_value = (!ex_mext || muldiv_ready || muldiv_done) && (!ex_fence || fence_done);
    wire mem_lsu_hit_now   = mem_valid && (mem_phase == MEM_REQ) && lsu_req_ready && lsu_resp_valid;
    wire mem_lsu_wait_done = mem_valid && (mem_phase == MEM_WAIT) && lsu_resp_valid;
    wire mem_transfer      = mem_valid && ((mem_phase == MEM_DONE) || mem_lsu_hit_now || mem_lsu_wait_done);
    wire mem_ready         = !mem_valid || mem_transfer;
    wire ex_transfer    = ex_valid && !ex_exception && ex_ready_value && mem_ready &&
                          (!ex_serial || !fetch_pending);
    wire ex_actual_taken    = ex_branch_taken || ex_jump;
    wire [31:0] ex_actual_target = ex_mret ? mepc_out :
                                   ((ex_inst[6:0] == 7'h67) ? {ex_alu[31:1], 1'b0} : ex_alu);
    wire [31:0] ex_fallthrough   = ex_pc + 32'd4;
    wire ex_mispredict      = (ex_actual_taken != ex_pred_taken) ||
                              (ex_actual_taken && (ex_actual_target != ex_pred_target));
    wire redirect           = ex_transfer && ex_mispredict;
    wire [31:0] redirect_pc = ex_actual_taken ? ex_actual_target : ex_fallthrough;

    // Alignment fast path uses only the low 2-bit address adder.
    wire [1:0] ex_addr_low      = ex_op1[1:0] + ex_imm[1:0];
    wire       csr_write_intent = (ex_csrop == 2'b01) || (ex_inst[19:15] != 5'd0);
    wire       ex_illegal       = !legal_encoding(ex_inst) ||
                                  (ex_csr && (!csr_valid ||
                                   ((ex_inst[31:30] == 2'b11) && csr_write_intent)));
    wire       ex_bad_target    = (ex_branch_taken || ex_jump) &&
                                  !ex_mret && !ex_ecall && ex_addr_low[1];
    wire       ex_bad_data      = (ex_read || ex_write) &&
                                  ((((ex_size == 3'd1) || (ex_size == 3'd5)) && ex_addr_low[0]) ||
                                   ((ex_size == 3'd2) && (ex_addr_low != 2'b00)));
    wire       ex_exception     = ex_illegal || ex_bad_target || ex_bad_data || ex_ecall;
    wire [31:0] exception_cause = ex_illegal    ? 32'd2 :
                                  ex_bad_target ? 32'd0 :
                                  ex_bad_data   ? (ex_write ? 32'd6 : 32'd4) : 32'd11;
    wire [31:0] exception_tval  = ex_illegal    ? ex_inst :
                                  ex_bad_target ? ex_actual_target :
                                  ex_bad_data   ? ex_alu : 32'b0;

    wire ex_trap_take = ex_valid && ex_exception && !mem_valid && !wb_valid && !fetch_pending;
    wire fence_flush  = ex_transfer && (ex_inst[6:0] == 7'h0f) && (ex_inst[14:12] == 3'b001);
    wire irq_take     = irq_pending && !fetch_pending && !id_valid &&
                        !ex_valid && !mem_valid && !wb_valid;

    wire ex_forward    = ex_valid && !ex_exception && ex_regwrite && (ex_rd != 5'd0) &&
                         !ex_read && ex_ready_value;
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
    wire redirect_any   = serial_enter || redirect || irq_take || ex_trap_take;
    wire ifu_resp_ready = fetch_drop || !id_valid || id_advance || redirect_any ||
                          (ex_valid && ex_exception);
    wire ifu_resp_fire  = ifu_resp_valid && ifu_resp_ready;
    wire ifu_slot_free  = !fetch_pending || (ifu_resp_fire && !fetch_drop);
    wire ifu_req_valid  = ifu_slot_free && !fetch_drop &&
                          (!id_valid || !id_serial) && !serial_busy &&
                          !irq_pending && !redirect_any && !(ex_valid && ex_exception);
    wire ifu_accept     = ifu_req_valid && ifu_req_ready;

    assign id_rs1_value = (rs1_ex_match && ex_forward)    ? ex_result :
                          (rs1_mem_match && mem_forward)  ? mem_result :
                          (wb_forward && (id_rs1_idx == wb_rd)) ? wb_result : rf_rs1;
    assign id_rs2_value = (rs2_ex_match && ex_forward)    ? ex_result :
                          (rs2_mem_match && mem_forward)  ? mem_result :
                          (wb_forward && (id_rs2_idx == wb_rd)) ? wb_result : rf_rs2;

    assign ex_op1    = ex_srca ? ex_rs1 : ex_pc;
    assign ex_op2    = ex_srcb ? ex_imm : ex_rs2;
    assign ex_result = ex_mext          ? muldiv_result :
                       (ex_mux == 2'b10) ? (ex_pc + 32'd4) :
                       (ex_mux == 2'b11) ? csr_rdata : ex_alu;
    assign debug_pc  = fetch_pc;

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

    always @(posedge clk) begin
        if (rst) begin
            fetch_pc       <= RESET_PC;
            fetch_pending  <= 1'b0;
            fetch_drop     <= 1'b0;
            if_pc          <= 32'b0; if_pred_taken <= 1'b0; if_pred_target <= 32'b0;
            id_valid       <= 1'b0;
            ex_valid       <= 1'b0;
            mem_valid      <= 1'b0;
            wb_valid       <= 1'b0;
            id_pc          <= 32'b0; id_inst <= 32'b0; id_pred_taken <= 1'b0; id_pred_target <= 32'b0;
            ex_pc          <= 32'b0; ex_inst <= 32'b0; ex_rs1 <= 32'b0; ex_rs2 <= 32'b0;
            ex_pred_taken  <= 1'b0; ex_pred_target <= 32'b0;
            mem_pc         <= 32'b0; mem_inst <= 32'b0; mem_addr <= 32'b0; mem_result <= 32'b0; mem_rd <= 5'd0;
            mem_regwrite   <= 1'b0; mem_read <= 1'b0; mem_write <= 1'b0;
            mem_serial_q   <= 1'b0; mem_ebreak_q <= 1'b0;
            mem_size       <= 3'd0; mem_phase <= MEM_DONE;
            wb_pc          <= 32'b0; wb_inst <= 32'b0; wb_result <= 32'b0; wb_rd <= 5'd0;
            wb_regwrite    <= 1'b0; wb_serial_q <= 1'b0; wb_ebreak_q <= 1'b0;
            retire_valid   <= 1'b0; retire_ebreak <= 1'b0;
            retire_pc      <= 32'b0; retire_inst <= 32'b0;
            retire_wen     <= 1'b0; retire_rd <= 5'd0; retire_wdata <= 32'b0;
            retire_trap    <= 1'b0; retire_irq <= 1'b0;
            retire_trap_pc <= 32'b0; retire_trap_cause <= 32'b0;
            bus_fault      <= 1'b0;
            perf_branch_resolved <= 1'b0; perf_branch_mispred <= 1'b0;
            muldiv_started <= 1'b0; muldiv_ready <= 1'b0;
            fence_done     <= 1'b0;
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
            retire_trap <= ex_trap_take || irq_take;
            retire_irq  <= irq_take;
            if (ex_trap_take || irq_take) begin
                retire_trap_pc    <= irq_take ? fetch_pc : ex_pc;
                retire_trap_cause <= irq_take ? 32'h8000_0007 : exception_cause;
            end
            perf_branch_resolved <= ex_transfer && ex_is_ctrl;
            perf_branch_mispred  <= ex_transfer && ex_is_ctrl && ex_mispredict;

            wb_valid <= mem_transfer;
            if (mem_transfer) begin
                wb_pc       <= mem_pc;
                wb_inst     <= mem_inst;
                wb_result   <= (mem_read && (mem_lsu_hit_now || mem_lsu_wait_done)) ? load_result : mem_result;
                wb_rd       <= mem_rd;
                wb_regwrite <= mem_regwrite;
                wb_serial_q <= mem_serial_q;
                wb_ebreak_q <= mem_ebreak_q;
                if ((mem_lsu_hit_now || mem_lsu_wait_done) && (lsu_resp != 2'b00))
                    bus_fault <= 1'b1;
            end

            if (mem_valid && (mem_phase == MEM_REQ) && lsu_req_ready && !lsu_resp_valid)
                mem_phase <= MEM_WAIT;
            if (mem_ready) begin
                mem_valid <= ex_transfer;
                if (ex_transfer) begin
                    mem_pc       <= ex_pc;
                    mem_inst     <= ex_inst;
                    mem_addr     <= ex_alu;
                    mem_result   <= ex_write ? ex_rs2 : ex_result;
                    mem_rd       <= ex_rd;
                    mem_regwrite <= ex_regwrite;
                    mem_read     <= ex_read;
                    mem_write    <= ex_write;
                    mem_serial_q <= ex_serial;
                    mem_ebreak_q <= (ex_inst == 32'h0010_0073);
                    mem_size     <= ex_size;
                    mem_phase    <= (ex_read || ex_write) ? MEM_REQ : MEM_DONE;
                end
            end

            if (ex_valid && ex_mext && !ex_exception && !muldiv_started) muldiv_started <= 1'b1;
            if (ex_valid && ex_mext && muldiv_done) muldiv_ready <= 1'b1;
            if (ex_valid && ex_fence && dcache_flush_done) fence_done <= 1'b1;
            if (!ex_valid || ex_transfer || ex_trap_take) begin
                ex_valid       <= id_advance;
                muldiv_started <= 1'b0;
                muldiv_ready   <= 1'b0;
                fence_done     <= 1'b0;
                if (id_advance) begin
                    ex_pc          <= id_pc;
                    ex_inst        <= id_inst;
                    ex_rs1         <= id_rs1_value;
                    ex_rs2         <= id_rs2_value;
                    ex_pred_taken  <= id_pred_taken;
                    ex_pred_target <= id_pred_target;
                end
            end

            if (ifu_resp_fire) begin
                fetch_pending <= ifu_accept;
                fetch_drop    <= 1'b0;
                if ((ifu_resp != 2'b00) && !fetch_drop && !redirect_any &&
                    !(ex_valid && ex_exception))
                    bus_fault <= 1'b1;
            end else if (ifu_accept) begin
                fetch_pending <= 1'b1;
            end

            if (id_advance) id_valid <= 1'b0;
            if (ifu_resp_fire && !fetch_drop && !redirect_any &&
                !(ex_valid && ex_exception)) begin
                id_valid       <= 1'b1;
                id_pc          <= if_pc;
                id_inst        <= ifu_rdata;
                id_pred_taken  <= if_pred_taken;
                id_pred_target <= if_pred_target;
            end

            if (ifu_accept) begin
                if_pc          <= fetch_pc;
                if_pred_taken  <= bpu_pred_taken;
                if_pred_target <= bpu_pred_target;
                fetch_pc       <= bpu_pred_taken ? bpu_pred_target : (fetch_pc + 32'd4);
            end

            if (redirect_any) begin
                id_valid <= 1'b0;
                if (fetch_pending && !ifu_resp_fire) fetch_drop <= 1'b1;
                if (ex_trap_take)      fetch_pc <= mtvec_out;
                else if (irq_take)     fetch_pc <= mtvec_out;
                else if (redirect)     fetch_pc <= redirect_pc;
                else if (serial_enter) fetch_pc <= id_pc + 32'd4;
            end
        end
    end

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
        .is_m_ext  (ex_mext),
        .is_mret   (ex_mret),
        .is_ecall  (ex_ecall)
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
        .start     (ex_valid && ex_mext && !ex_exception && !muldiv_started),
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
        .is_ecall        (1'b0),
        .timer_irq       (timer_irq),
        .take_irq        (irq_take),
        .take_exception  (ex_trap_take),
        .exception_cause (exception_cause),
        .exception_tval  (exception_tval),
        .epc             (irq_take ? fetch_pc : ex_pc),
        .csr_rdata       (csr_rdata),
        .csr_valid       (csr_valid),
        .mepc_out        (mepc_out),
        .mtvec_out       (mtvec_out),
        .irq_pending     (irq_pending)
    );

    exn_bpu #(
        .INDEX_BITS (5)
    ) u_bpu (
        .clk             (clk),
        .rst             (rst),
        .flush           (fence_flush),
        .pred_pc_word    (fetch_pc[31:2]),
        .pred_taken      (bpu_pred_taken),
        .pred_target     (bpu_pred_target),
        .upd_valid       (ex_transfer && (ex_is_ctrl || ex_pred_taken)),
        .upd_pc_word     (ex_pc[31:2]),
        .upd_is_ctrl     (ex_is_ctrl),
        .upd_is_cond     (ex_is_cond),
        .upd_is_call     (ex_is_call),
        .upd_is_ret      (ex_is_ret),
        .upd_taken       (ex_actual_taken),
        .upd_target_word (ex_actual_target[31:2])
    );

    exn_icache #(
        .INDEX_BITS   (ICACHE_INDEX_BITS),
        .BURST_ENABLE (ICACHE_BURST_ENABLE)
    ) u_icache (
        .clk             (clk),
        .rst             (rst),
        .cpu_req_valid   (ifu_req_valid),
        .cpu_req_ready   (ifu_req_ready),
        .cpu_addr        (fetch_pc),
        .cpu_resp_valid  (ifu_resp_valid),
        .cpu_resp_ready  (ifu_resp_ready),
        .cpu_rdata       (ifu_rdata),
        .cpu_resp        (ifu_resp),
        .mem_req_valid   (mem_ifu_req_valid),
        .mem_req_ready   (mem_ifu_req_ready),
        .mem_addr        (mem_ifu_addr),
        .mem_len         (mem_ifu_len),
        .mem_resp_valid  (mem_ifu_resp_valid),
        .mem_resp_last   (mem_ifu_resp_last),
        .mem_rdata       (mem_ifu_rdata),
        .mem_resp        (mem_ifu_resp),
        .flush           (fence_flush),
        .invalidate      (mem_valid && mem_write && (mem_phase == MEM_REQ) && lsu_req_ready),
        .invalidate_addr (mem_addr),
        .perf_hit        (perf_icache_hit),
        .perf_miss       (perf_icache_miss)
    );

    exn_dcache #(
        .SET_BITS (DCACHE_INDEX_BITS)
    ) u_dcache (
        .clk               (clk),
        .rst               (rst),
        .cpu_req_valid     (mem_valid && (mem_phase == MEM_REQ)),
        .cpu_req_ready     (lsu_req_ready),
        .cpu_write         (mem_write),
        .cpu_addr          (mem_addr),
        .cpu_size          (access_size),
        .cpu_wdata         (store_data),
        .cpu_wstrb         (store_mask),
        .cpu_resp_valid    (lsu_resp_valid),
        .cpu_rdata         (lsu_rdata),
        .cpu_resp          (lsu_resp),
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
        .CLINT_BASE_HI (CLINT_BASE_HI)
    ) u_router (
        .clk         (clk),
        .rst         (rst),
        .timer_irq   (timer_irq),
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
