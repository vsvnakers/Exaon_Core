module exn_core_tb #(
    parameter        MEM_WORDS           = 16384,
    parameter [31:0] MEM_BASE            = 32'h8000_0000,
    parameter        ICACHE_BURST_ENABLE = 1
)(
    input  logic clk,
    input  logic rst_n,
    output logic done,
    output logic pass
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

    logic        retire_valid, retire_ebreak, bus_fault;
    logic [31:0] retire_pc, debug_pc, debug_a0;

    exn_axi4_top #(
        .RESET_PC            (MEM_BASE),
        .ICACHE_INDEX_BITS   (4),
        .ICACHE_BURST_ENABLE (ICACHE_BURST_ENABLE),
        .ENABLE_CLINT        (1),
        .CLINT_BASE_HI       (16'h0200)
    ) dut (
        .clk           (clk),
        .rst_n         (rst_n),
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
        .retire_valid  (retire_valid),
        .retire_ebreak (retire_ebreak),
        .retire_pc     (retire_pc),
        .bus_fault     (bus_fault),
        .debug_pc      (debug_pc),
        .debug_a0      (debug_a0)
    );

    logic [31:0] mem [0:MEM_WORDS-1];
    string       hex_file;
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

    logic        aw_have, w_have;
    logic [31:0] aw_addr_q;
    logic [3:0]  aw_id_q;
    logic [31:0] w_data_q;
    logic [3:0]  w_strb_q;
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
        max_cycles = 200000;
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

    assign m_axi_awready = !aw_have && !b_valid_q && allow_aw;
    assign m_axi_wready  = !w_have  && !b_valid_q && allow_w;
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
            w_have       <= 1'b0;
            aw_addr_q    <= 32'b0;
            aw_id_q      <= 4'b0;
            w_data_q     <= 32'b0;
            w_strb_q     <= 4'b0;
            b_valid_q    <= 1'b0;
            b_resp_q     <= 2'b00;
            b_id_q       <= 4'b0;
        end else if (!done) begin
            prng        <= xorshift32(prng);
            cycle_count <= cycle_count + 1;
            if (retire_valid)
                retire_count <= retire_count + 1;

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

            // Write channel
            if (b_valid_q && m_axi_bready)
                b_valid_q <= 1'b0;

            if (m_axi_awvalid && m_axi_awready) begin
                aw_have   <= 1'b1;
                aw_addr_q <= m_axi_awaddr;
                aw_id_q   <= m_axi_awid;
            end
            if (m_axi_wvalid && m_axi_wready) begin
                w_have   <= 1'b1;
                w_data_q <= m_axi_wdata;
                w_strb_q <= m_axi_wstrb;
            end

            if (aw_have && w_have && !b_valid_q && allow_b) begin
                logic [31:0] widx;
                widx = (aw_addr_q - MEM_BASE) >> 2;
                if (in_ram(aw_addr_q)) begin
                    if (w_strb_q[0]) mem[widx][7:0]   <= w_data_q[7:0];
                    if (w_strb_q[1]) mem[widx][15:8]  <= w_data_q[15:8];
                    if (w_strb_q[2]) mem[widx][23:16] <= w_data_q[23:16];
                    if (w_strb_q[3]) mem[widx][31:24] <= w_data_q[31:24];
                    b_resp_q <= 2'b00;
                end else begin
                    b_resp_q <= 2'b10;
                end
                b_id_q    <= aw_id_q;
                b_valid_q <= 1'b1;
                aw_have   <= 1'b0;
                w_have    <= 1'b0;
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
                    $display("PASS %s seed=%0d cycles=%0d retired=%0d",
                             hex_file, seed, cycle_count, retire_count);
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
