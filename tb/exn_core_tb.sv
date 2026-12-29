module exn_core_tb #(
    parameter        MEM_WORDS           = 16384,
    parameter [31:0] MEM_BASE            = 32'h8000_0000,
    parameter        ICACHE_INDEX_BITS   = 4,
    parameter        DCACHE_INDEX_BITS   = 4,
    parameter        L2_INDEX_BITS       = 0,
    parameter        ICACHE_BURST_ENABLE = 1
)(
    input  logic clk,
    input  logic rst_n,
    output logic done,
    output logic pass,
    output logic        retire_valid_o,
    output logic        retire_ebreak_o,
    output logic [31:0] retire_pc_o,
    output logic [31:0] retire_inst_o,
    output logic        retire_wen_o,
    output logic [4:0]  retire_rd_o,
    output logic [31:0] retire_wdata_o,
    output logic retire2_valid_o,
    output logic [31:0] retire2_pc_o,
    output logic [31:0] retire2_inst_o,
    output logic retire2_wen_o,
    output logic [4:0] retire2_rd_o,
    output logic [31:0] retire2_wdata_o,
    output logic        retire_trap_o,
    output logic        retire_irq_o,
    output logic [31:0] retire_trap_pc_o,
    output logic [31:0] retire_trap_cause_o,
    output logic [31:0] debug_a0_o,
    output logic        perf_icache_hit_o,
    output logic        perf_icache_miss_o,
    output logic        perf_dcache_hit_o,
    output logic        perf_dcache_miss_o,
    output logic        perf_branch_resolved_o,
    output logic        perf_branch_mispred_o,
    output logic [2:0]  perf_issue_o,
    output logic        perf_mul_pair_o,
    output logic        perf_load_bypass_o,
    output logic        perf_scan_o,
    output logic        perf_flush_o,
    output logic        perf_write_o,
    output logic [31:0] fence_ram_a_o,
    output logic [31:0] fence_ram_b_o
);
    localparam [31:0] MEM_SIZE = MEM_WORDS * 4;

    logic        m_axi_awvalid, m_axi_awready;
    logic [3:0]  m_axi_awid;
    logic [31:0] m_axi_awaddr;
    logic [7:0]  m_axi_awlen;
    logic [2:0]  m_axi_awsize;
    logic [1:0]  m_axi_awburst;

    logic        m_axi_wvalid, m_axi_wready;
    logic [31:0] m_axi_wdata;
    logic [3:0]  m_axi_wstrb;
    logic        m_axi_wlast;

    logic        m_axi_bvalid, m_axi_bready;
    logic [3:0]  m_axi_bid;
    logic [1:0]  m_axi_bresp;

    logic        m_axi_arvalid, m_axi_arready;
    logic [3:0]  m_axi_arid;
    logic [31:0] m_axi_araddr;
    logic [7:0]  m_axi_arlen;
    logic [2:0]  m_axi_arsize;
    logic [1:0]  m_axi_arburst;

    logic        m_axi_rvalid, m_axi_rready;
    logic [3:0]  m_axi_rid;
    logic [31:0] m_axi_rdata;
    logic [1:0]  m_axi_rresp;
    logic        m_axi_rlast;

    logic        retire_valid, retire_ebreak, retire_wen, retire_trap, retire_irq, bus_fault;
    logic [31:0] retire_pc, retire_inst, retire_wdata, retire_trap_pc, retire_trap_cause;
    logic [4:0]  retire_rd;
    logic [31:0] debug_pc, debug_a0;
    logic        perf_icache_hit, perf_icache_miss;
    logic        perf_dcache_hit, perf_dcache_miss;
    logic        perf_branch_resolved, perf_branch_mispred;

    assign retire_valid_o         = retire_valid;
    assign retire_ebreak_o        = retire_ebreak;
    assign retire_pc_o            = retire_pc;
    assign retire_inst_o          = retire_inst;
    assign retire_wen_o           = retire_wen;
    assign retire_rd_o            = retire_rd;
    assign retire_wdata_o         = retire_wdata;
    assign retire_trap_o          = retire_trap;
    assign retire_irq_o           = retire_irq;
    assign retire_trap_pc_o       = retire_trap_pc;
    assign retire_trap_cause_o    = retire_trap_cause;
    assign debug_a0_o             = debug_a0;
    assign perf_icache_hit_o      = perf_icache_hit;
    assign perf_icache_miss_o     = perf_icache_miss;
    assign perf_dcache_hit_o      = perf_dcache_hit;
    assign perf_dcache_miss_o     = perf_dcache_miss;
    assign perf_branch_resolved_o = perf_branch_resolved;
    assign perf_branch_mispred_o  = perf_branch_mispred;

    exn_axi4_top #(
        .RESET_PC            (MEM_BASE),
        .ICACHE_INDEX_BITS   (ICACHE_INDEX_BITS),
        .ICACHE_BURST_ENABLE (ICACHE_BURST_ENABLE),
        .L2_INDEX_BITS       (L2_INDEX_BITS),
        .DCACHE_INDEX_BITS   (DCACHE_INDEX_BITS),
        .ENABLE_CLINT        (1),
        .CLINT_BASE_HI       (16'h0200)
    ) dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .uart_tx_valid (),
        .uart_tx_data  (),
        .uart_rx_valid (1'b0),
        .uart_rx_data  (8'h00),
        .uart_rx_ready (),
        .m_axi_awvalid (m_axi_awvalid),
        .m_axi_awready (m_axi_awready),
        .m_axi_awid    (m_axi_awid),
        .m_axi_awaddr  (m_axi_awaddr),
        .m_axi_awlen   (m_axi_awlen),
        .m_axi_awsize  (m_axi_awsize),
        .m_axi_awburst (m_axi_awburst),
        .m_axi_wvalid  (m_axi_wvalid),
        .m_axi_wready  (m_axi_wready),
        .m_axi_wdata   (m_axi_wdata),
        .m_axi_wstrb   (m_axi_wstrb),
        .m_axi_wlast   (m_axi_wlast),
        .m_axi_bvalid  (m_axi_bvalid),
        .m_axi_bready  (m_axi_bready),
        .m_axi_bid     (m_axi_bid),
        .m_axi_bresp   (m_axi_bresp),
        .m_axi_arvalid (m_axi_arvalid),
        .m_axi_arready (m_axi_arready),
        .m_axi_arid    (m_axi_arid),
        .m_axi_araddr  (m_axi_araddr),
        .m_axi_arlen   (m_axi_arlen),
        .m_axi_arsize  (m_axi_arsize),
        .m_axi_arburst (m_axi_arburst),
        .m_axi_rvalid  (m_axi_rvalid),
        .m_axi_rready  (m_axi_rready),
        .m_axi_rid     (m_axi_rid),
        .m_axi_rdata   (m_axi_rdata),
        .m_axi_rresp   (m_axi_rresp),
        .m_axi_rlast   (m_axi_rlast),
        .retire_valid         (retire_valid),
        .retire_ebreak        (retire_ebreak),
        .retire_pc            (retire_pc),
        .retire_inst          (retire_inst),
        .retire_wen           (retire_wen),
        .retire_rd            (retire_rd),
        .retire_wdata         (retire_wdata),
        .retire2_valid         (retire2_valid_o),
        .retire2_pc            (retire2_pc_o),
        .retire2_inst          (retire2_inst_o),
        .retire2_wen           (retire2_wen_o),
        .retire2_rd            (retire2_rd_o),
        .retire2_wdata         (retire2_wdata_o),
        .retire_trap          (retire_trap),
        .retire_irq           (retire_irq),
        .retire_trap_pc       (retire_trap_pc),
        .retire_trap_cause    (retire_trap_cause),
        .bus_fault            (bus_fault),
        .debug_pc             (debug_pc),
        .debug_a0             (debug_a0),
        .perf_icache_hit      (perf_icache_hit),
        .perf_icache_miss     (perf_icache_miss),
        .perf_dcache_hit      (perf_dcache_hit),
        .perf_dcache_miss     (perf_dcache_miss),
        .perf_branch_resolved (perf_branch_resolved),
        .perf_branch_mispred  (perf_branch_mispred)
    );

    logic [31:0] mem [0:MEM_WORDS-1];
    string       hex_file;
    // Observe backing RAM directly so cached loads cannot mask a bad writeback.
    assign fence_ram_a_o = mem['h3ff0 >> 2];
    assign fence_ram_b_o = mem['h4ff0 >> 2];

    // Follow the predicted stream independently of ID backpressure. Both
    // fall-through slots may span a predicted branch or a split RVC word.
    reg [31:0] expected_fetch;
    // A fault on the first halfword consumes only that halfword. A fault
    // on the second has tval=PC+2 and consumes the full split instruction.
    wire first_fault = dut.u_core.fetch_out_fault != 0 &&
                       dut.u_core.fetch_out_fault_addr == dut.u_core.fetch_out_pc;
    wire [31:0] after_first = dut.u_core.fetch_out_pred_taken ?
        dut.u_core.fetch_out_pred_target :
        dut.u_core.fetch_out_pc + ((first_fault || dut.u_core.fetch_out_is_rvc) ? 2 : 4);
    always @(posedge clk) begin
        if (!rst_n)
            expected_fetch <= MEM_BASE;
        else if (dut.u_core.redirect_any)
            expected_fetch <= dut.u_core.ext_redirect_pc;
        else if (dut.u_core.refill) begin
            if (dut.u_core.fetch_out_pc != expected_fetch)
                $fatal(1, "IF/ID expected %h got %h", expected_fetch, dut.u_core.fetch_out_pc);
            if (dut.u_core.refill_two && dut.u_core.fetch2_pc != after_first)
                $fatal(1, "IF/ID second slot expected %h got %h", after_first, dut.u_core.fetch2_pc);
            expected_fetch <= !dut.u_core.refill_two ? after_first :
                dut.u_core.fetch2_pred ? dut.u_core.fetch2_target :
                dut.u_core.fetch2_pc + (dut.u_core.fetch2_rvc ? 2 : 4);
        end
        if (rst_n && dut.u_core.spill1_valid && !dut.u_core.spill0_valid)
            $fatal(1, "IF/ID buffer gap");
        if (rst_n && dut.u_core.fetch_pending && !dut.u_core.u_ifetch.ic_drop &&
            dut.u_core.u_ifetch.q_count > 4)
            $fatal(1, "Outstanding fetch without four reserved halfwords");
    end

    // Check both unconditionally advancing return boundaries and the
    // branch annul path. A killed younger ALU must never reach MEM.
    bit tracking, expect_mr, expect_mr2, expect_wb, expect_wb2, annulled;
    logic [31:0] expected_mr_pc, expected_wb_pc;
    always @(posedge clk) begin
        tracking <= rst_n;
        if (rst_n && tracking) begin
            if (dut.u_core.mr_valid != expect_mr || dut.u_core.mr2_valid != expect_mr2 ||
                (expect_mr && dut.u_core.mr_pc != expected_mr_pc))
                $fatal(1, "MEM/MR mismatch");
            if (dut.u_core.wb_valid != expect_wb || dut.u_core.wb2_valid != expect_wb2 ||
                (expect_wb && dut.u_core.wb_pc != expected_wb_pc))
                $fatal(1, "MR/WB mismatch");
            if (annulled && (dut.u_core.mem2_valid || dut.u_core.pd_valid || dut.u_core.id_valid))
                $fatal(1, "Redirect preserved younger instructions");
        end
        expect_mr <= dut.u_core.mem_transfer;
        expect_mr2 <= dut.u_core.mem_transfer && dut.u_core.mem2_valid;
        expected_mr_pc <= dut.u_core.mem_pc;
        expect_wb <= dut.u_core.mr_valid;
        expect_wb2 <= dut.u_core.mr2_valid;
        expected_wb_pc <= dut.u_core.mr_pc;
        annulled <= dut.u_core.redirect && dut.u_core.ex2_valid && !dut.u_core.ex2_branch;
    end

    // A product and its original instruction must reach MR together.
`ifdef EXN_VECTOR
    integer overlap, chained_store, chained_reduce, merged_stores, blocked_cycles;
    always @(posedge clk) begin
        if (!rst_n) begin
            overlap <= 0;
            chained_store <= 0;
            chained_reduce <= 0;
            merged_stores <= 0;
            blocked_cycles <= 0;
        end else begin
            if (dut.u_core.v_busy && dut.u_core.ex_transfer && !dut.u_core.ex_vec)
                overlap <= overlap + 1;
            if (dut.u_core.u_vector.accepted && dut.u_core.v_store) begin
                if (dut.u_core.u_vector.chain_store) chained_store <= chained_store + 1;
                if (dut.u_core.u_vector.merged) merged_stores <= merged_stores + 1;
            end
            if (dut.u_core.u_vector.state == 1 && dut.u_core.u_vector.chain_reduce &&
                dut.u_core.u_vector.prefix_ready) chained_reduce <= chained_reduce + 1;
            if (dut.u_core.u_vector.valid && dut.u_core.u_vector.state == 0 &&
                dut.u_core.u_vector.blocked) blocked_cycles <= blocked_cycles + 1;
            if (dut.u_core.v_busy && (dut.u_core.any_exc_take || dut.u_core.irq_take))
                $fatal(1, "trap with pending vector result");
            if (retire_ebreak && $test$plusargs("CHECK_CHAIN")) begin
                $display("overlap=%0d store_chain=%0d reduce_chain=%0d merged_stores=%0d blocked=%0d",
                         overlap, chained_store, chained_reduce, merged_stores, blocked_cycles);
                if (overlap == 0 || chained_store == 0 || chained_reduce == 0 ||
                    merged_stores != 20 || blocked_cycles == 0)
                    $fatal(1, "missing vector overlap or unexpected store count");
            end
        end
    end
    // bench_vector.S brackets each warmed kernel with reads of cycle.
    logic [31:0] kernel_start;
    logic measure_vector;
    integer load_cycles, store_cycles, alu_cycles;
    always @(posedge clk) begin
        if (!rst_n || (retire_valid && retire_inst == 32'hc0002b73)) begin
            measure_vector <= rst_n;
            load_cycles <= 0;
            store_cycles <= 0;
            alu_cycles <= 0;
        end else if (measure_vector) begin
            if (retire_valid && retire_inst == 32'hc0002bf3)
                measure_vector <= 0;
            if (dut.u_core.ex_valid && dut.u_core.ex_vec) begin
                case (dut.u_core.ex_inst[6:0])
                    7'h07: load_cycles <= load_cycles + 1;
                    7'h27: store_cycles <= store_cycles + 1;
                    default: alu_cycles <= alu_cycles + 1;
                endcase
            end
        end
    end
    always @(posedge clk) begin
        if (rst_n && $test$plusargs("VECTOR_BENCH") && retire_valid &&
            retire_inst[31:12] == 20'hc0002 && retire_inst[6:0] == 7'h73) begin
            case (retire_rd)
                20,22,24: kernel_start <= retire_wdata;
                21: $display("scalar_cycles=%0d", retire_wdata - kernel_start);
                25: $display("dp4a_cycles=%0d", retire_wdata - kernel_start);
                23: $display("vector_cycles=%0d load_ex=%0d store_ex=%0d alu_ex=%0d",
                             retire_wdata - kernel_start, load_cycles, store_cycles, alu_cycles);
                default: ;
            endcase
        end
    end
`endif
    wire mr_is_mul = dut.u_core.mr_valid &&
                     dut.u_core.mr_inst[6:0] == 7'h33 &&
                     dut.u_core.mr_inst[31:25] == 7'h01 && !dut.u_core.mr_inst[14];
    always @(posedge clk) begin
        if (rst_n && retire2_valid_o && (!retire_valid || retire_trap || retire_ebreak ||
            retire2_pc_o != retire_pc + (retire_inst[1:0] == 3 ? 4 : 2) ||
            (retire_wen && retire2_wen_o && retire2_rd_o == retire_rd)))
            $fatal(1, "Invalid dual commit at %h", retire_pc);
        if (rst_n && dut.u_core.u_ifetch.q_count > 8) $fatal(1, "IF queue overflow");
        if (rst_n && ((dut.u_core.ex2_valid && !dut.u_core.ex_valid) ||
                      (dut.u_core.mem2_valid && !dut.u_core.mem_valid) ||
                      (dut.u_core.pd2_valid && !dut.u_core.pd_valid) ||
                      (dut.u_core.mr2_valid && !dut.u_core.mr_valid) ||
                      (dut.u_core.wb2_valid && !dut.u_core.wb_valid) ||
                      (dut.u_core.commit2_valid && !dut.u_core.commit_valid)))
            $fatal(1, "Orphaned second slot");
        if (rst_n && dut.u_core.late3 &&
            (dut.u_core.mr_tag == 0 || dut.u_core.mr_tag != dut.u_core.ex2_inst[19:15]))
            $fatal(1, "Missing slot 2 late rs1");
        if (rst_n && dut.u_core.late4 &&
            (dut.u_core.mr_tag == 0 || dut.u_core.mr_tag != dut.u_core.ex2_inst[24:20]))
            $fatal(1, "Missing slot 2 late rs2");
        if (rst_n && dut.u_core.mul_done != mr_is_mul)
            $fatal(1, "Multiplier/MR mismatch at pc=%h", dut.u_core.mr_pc);
        if (rst_n && dut.u_core.ex_late1 &&
            (dut.u_core.mr_tag == 0 || dut.u_core.mr_tag != dut.u_core.ex_inst[19:15]))
            $fatal(1, "Missing late rs1 at pc=%h", dut.u_core.ex_pc);
        if (rst_n && dut.u_core.ex_late2 &&
            (dut.u_core.mr_tag == 0 || dut.u_core.mr_tag != dut.u_core.ex_inst[24:20]))
            $fatal(1, "Missing late rs2 at pc=%h", dut.u_core.ex_pc);
    end

    // Sample the pre-edge issue decision once per cycle. Keep instrumentation
    // in the harness so the synthesized core and its port list stay unchanged.
    always_ff @(posedge clk) begin
        if (dut.u_core.id_advance)
            perf_issue_o <= 0;
        else if (dut.u_core.redirect_any)
            perf_issue_o <= 1;
        else if (!dut.u_core.mem_ready)
            perf_issue_o <= 2;
        else if (dut.u_core.ex_valid && dut.u_core.ex_mext &&
                 (!dut.u_core.ex_ready_value || (dut.u_core.id_valid && dut.u_core.data_stall)))
            perf_issue_o <= 3;
        else if (dut.u_core.dcache_flush_req || dut.u_core.dcache_flush_done)
            perf_issue_o <= 4;
        else if (dut.u_core.id_valid && dut.u_core.data_stall)
            perf_issue_o <= 5;
        else if (dut.u_core.if_hold_fetch || dut.u_core.id_valid)
            perf_issue_o <= 6;
        else
            perf_issue_o <= 7;

        perf_mul_pair_o <= dut.u_core.ex_transfer && dut.u_core.ex_mul &&
                           dut.u_core.mem_valid && dut.u_core.mem_mul;
        perf_load_bypass_o <= (dut.u_core.ex_late1 || dut.u_core.ex_late2) &&
                              dut.u_core.mr_inst[6:0] == 7'h03;
        perf_scan_o <= (dut.u_core.u_dcache.state == dut.u_core.u_dcache.S_FLUSH_SCAN)
                       && (dut.u_core.u_dcache.flush_ptr == 0);
        perf_flush_o <= dut.u_core.dcache_flush_done;
        perf_write_o <= m_axi_awvalid && m_axi_awready;
    end

    int unsigned seed;
    int unsigned max_cycles;
    logic [31:0] prng;
    int unsigned cycle_count;
    int unsigned retire_count;

    // AXI4 slave state
    logic        rd_active;
    logic [31:0] rd_addr;
    logic [7:0]  rd_rem;
    logic [3:0]  rd_id;
    logic        rd_valid_q;
    logic [31:0] rd_data_q;
    logic [1:0]  rd_resp_q;
    logic        rd_last_q;

    logic        aw_have, wr_need_b;
    logic [31:0] aw_addr_q;
    logic [7:0]  aw_rem_q;
    logic [3:0]  aw_id_q;
    logic [1:0]  wr_resp_q;
    logic        b_valid_q;
    logic [1:0]  b_resp_q;
    logic [3:0]  b_id_q;

    function automatic logic [31:0] xorshift32(input logic [31:0] x);
        logic [31:0] t;
        t = x ^ (x << 13);
        t = t ^ (t >> 17);
        t = t ^ (t << 5);
        return t;
    endfunction

    function automatic logic in_ram(input logic [31:0] addr);
        return (addr >= MEM_BASE) && (addr < (MEM_BASE + MEM_SIZE));
    endfunction

    initial begin
        for (int i = 0; i < MEM_WORDS; i++)
            mem[i] = 32'h0000_0013; // nop

        seed = 0;
        max_cycles = 2000000;
        void'($value$plusargs("SEED=%d", seed));
        void'($value$plusargs("MAX_CYCLES=%d", max_cycles));

        if (!$value$plusargs("HEX=%s", hex_file)) begin
            $display("ERROR: specify +HEX=<program.hex>");
            $fatal(1);
        end
        $readmemh(hex_file, mem);
    end

    wire stall_enable = (seed != 0);
    wire allow_ar     = !stall_enable || (prng[1:0] != 2'b00);
    wire allow_r      = !stall_enable || (prng[3:2] != 2'b00);
    wire allow_aw     = !stall_enable || (prng[5:4] != 2'b00);
    wire allow_w      = !stall_enable || (prng[7:6] != 2'b00);
    wire allow_b      = !stall_enable || (prng[9:8] != 2'b00);

    assign m_axi_arready = !rd_active && !rd_valid_q && allow_ar;
    assign m_axi_rvalid  = rd_valid_q;
    assign m_axi_rdata   = rd_data_q;
    assign m_axi_rresp   = rd_resp_q;
    assign m_axi_rlast   = rd_last_q;
    assign m_axi_rid     = rd_id;

    assign m_axi_awready = !aw_have && !wr_need_b && !b_valid_q && allow_aw;
    assign m_axi_wready  =  aw_have && !wr_need_b && !b_valid_q && allow_w;
    assign m_axi_bvalid  = b_valid_q;
    assign m_axi_bresp   = b_resp_q;
    assign m_axi_bid     = b_id_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            prng         <= (seed == 0) ? 32'h1 : seed;
            cycle_count  <= 0;
            retire_count <= 0;
            done         <= 1'b0;
            pass         <= 1'b0;

            rd_active    <= 1'b0;
            rd_addr      <= 32'b0;
            rd_rem       <= 8'b0;
            rd_id        <= 4'b0;
            rd_valid_q   <= 1'b0;
            rd_data_q    <= 32'b0;
            rd_resp_q    <= 2'b00;
            rd_last_q    <= 1'b0;

            aw_have      <= 1'b0;
            wr_need_b    <= 1'b0;
            aw_addr_q    <= 32'b0;
            aw_rem_q     <= 8'b0;
            aw_id_q      <= 4'b0;
            wr_resp_q    <= 2'b00;
            b_valid_q    <= 1'b0;
            b_resp_q     <= 2'b00;
            b_id_q       <= 4'b0;
        end else if (!done) begin
            prng        <= xorshift32(prng);
            cycle_count <= cycle_count + 1;
            if (retire_valid)
                retire_count <= retire_count + 1 + {31'b0,retire2_valid_o};

            // Read channel
            if (rd_valid_q && m_axi_rready)
                rd_valid_q <= 1'b0;

            if (m_axi_arvalid && m_axi_arready) begin
                rd_active <= 1'b1;
                rd_addr   <= m_axi_araddr;
                rd_rem    <= m_axi_arlen;
                rd_id     <= m_axi_arid;
            end else if (rd_active && (!rd_valid_q || m_axi_rready) && allow_r) begin
                logic [31:0] widx;
                widx = (rd_addr - MEM_BASE) >> 2;
                rd_valid_q <= 1'b1;
                if (in_ram(rd_addr)) begin
                    rd_data_q <= mem[widx];
                    rd_resp_q <= 2'b00;
                end else begin
                    rd_data_q <= 32'b0;
                    rd_resp_q <= 2'b10;
                end
                rd_last_q <= (rd_rem == 8'd0);
                if (rd_rem == 8'd0) begin
                    rd_active <= 1'b0;
                end else begin
                    rd_rem  <= rd_rem - 8'd1;
                    rd_addr <= rd_addr + 32'd4;
                end
            end

            // Write channel (supports single-beat and INCR bursts)
            if (b_valid_q && m_axi_bready)
                b_valid_q <= 1'b0;

            if (m_axi_awvalid && m_axi_awready) begin
                aw_have   <= 1'b1;
                aw_addr_q <= m_axi_awaddr;
                aw_rem_q  <= m_axi_awlen;
                aw_id_q   <= m_axi_awid;
                wr_resp_q <= 2'b00;
            end

            if (m_axi_wvalid && m_axi_wready) begin
                logic [31:0] widx;
                logic [1:0]  beat_resp;
                widx = (aw_addr_q - MEM_BASE) >> 2;
                if (in_ram(aw_addr_q)) begin
                    if (m_axi_wstrb[0]) mem[widx][7:0]   <= m_axi_wdata[7:0];
                    if (m_axi_wstrb[1]) mem[widx][15:8]  <= m_axi_wdata[15:8];
                    if (m_axi_wstrb[2]) mem[widx][23:16] <= m_axi_wdata[23:16];
                    if (m_axi_wstrb[3]) mem[widx][31:24] <= m_axi_wdata[31:24];
                    beat_resp = wr_resp_q;
                end else begin
                    beat_resp = 2'b10;
                end
                wr_resp_q <= beat_resp;

                if (m_axi_wlast || (aw_rem_q == 8'd0)) begin
                    aw_have   <= 1'b0;
                    wr_need_b <= 1'b1;
                end else begin
                    aw_addr_q <= aw_addr_q + 32'd4;
                    aw_rem_q  <= aw_rem_q - 8'd1;
                end
            end

            if (wr_need_b && !b_valid_q && allow_b) begin
                b_id_q    <= aw_id_q;
                b_resp_q  <= wr_resp_q;
                b_valid_q <= 1'b1;
                wr_need_b <= 1'b0;
            end

            // Completion checks
            if (bus_fault) begin
                $display("FAIL %s seed=%0d: unexpected bus_fault at pc=0x%08x",
                         hex_file, seed, debug_pc);
                done <= 1'b1;
                pass <= 1'b0;
            end else if (retire_ebreak) begin
                done <= 1'b1;
                if (debug_a0 == 32'd0) begin
                    pass <= 1'b1;
                end else begin
                    pass <= 1'b0;
                    $display("FAIL %s seed=%0d code=%0d pc=0x%08x",
                             hex_file, seed, debug_a0, retire_pc);
                end
            end else if (cycle_count >= max_cycles) begin
                $display("FAIL %s seed=%0d: timeout after %0d cycles (pc=0x%08x)",
                         hex_file, seed, cycle_count, debug_pc);
                done <= 1'b1;
                pass <= 1'b0;
            end
        end
    end
endmodule
