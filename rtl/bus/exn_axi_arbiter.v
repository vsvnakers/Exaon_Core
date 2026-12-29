module exn_axi_arbiter #(
    parameter L2_INDEX_BITS = 0  // disabled, or log2(number of 16-byte lines)
)(
    input         clk,
    input         rst,
    input         invalidate_l2,

    // IFU read channel
    input         ifu_req_valid,
    output        ifu_req_ready,
    input  [31:0] ifu_addr,
    input  [7:0]  ifu_len,
    output        ifu_resp_valid,
    output        ifu_resp_last,
    output [31:0] ifu_rdata,
    output [1:0]  ifu_resp,

    // LSU / D-Cache read channel
    input         lsu_rd_req_valid,
    output        lsu_rd_req_ready,
    input  [31:0] lsu_rd_addr,
    input  [7:0]  lsu_rd_len,
    input  [2:0]  lsu_rd_size,
    output        lsu_rd_resp_valid,
    output        lsu_rd_resp_last,
    output [31:0] lsu_rd_rdata,
    output [1:0]  lsu_rd_resp,

    // LSU / D-Cache write channel (supports single-beat and 4-beat INCR bursts)
    input         lsu_wr_req_valid,
    output        lsu_wr_req_ready,
    input  [31:0] lsu_wr_addr,
    input  [7:0]  lsu_wr_len,
    input  [2:0]  lsu_wr_size,
    input         lsu_wr_wvalid,
    output        lsu_wr_wready,
    input  [31:0] lsu_wr_wdata,
    input  [3:0]  lsu_wr_wstrb,
    input         lsu_wr_wlast,
    output        lsu_wr_bvalid,
    output [1:0]  lsu_wr_bresp,

    // AXI4 master read channel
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

    // AXI4 master write channel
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
    // Independent Read FSM and Write FSM allow concurrent read/write transactions,
    // guarded only against same-cacheline read-after-write hazards.
    localparam [1:0] RD_IDLE = 2'd0, RD_ADDR = 2'd1, RD_DATA = 2'd2, RD_LOOK = 2'd3;
    localparam [1:0] WR_IDLE = 2'd0, WR_ACTIVE = 2'd1, WR_RESP = 2'd2;

    reg [1:0]  rd_state;
    reg        rd_owner_lsu;
    reg [31:0] rd_addr_q;
    reg [7:0]  rd_len_q;
    reg [2:0]  rd_size_q;

    reg [1:0]  wr_state;
    reg [31:0] wr_addr_q;
    reg [7:0]  wr_len_q;
    reg [2:0]  wr_size_q;
    reg        aw_done;
    reg        w_done;

    wire wr_busy        = (wr_state != WR_IDLE);
    wire lsu_rd_hazard  = wr_busy && (lsu_rd_addr[31:4] == wr_addr_q[31:4]);
    wire ifu_rd_hazard  = wr_busy && (ifu_addr[31:4]    == wr_addr_q[31:4]);

    // LSU read has priority over IFU read when both request in RD_IDLE.
    assign lsu_rd_req_ready  = (rd_state == RD_IDLE) && !lsu_rd_hazard;
    assign ifu_req_ready     = (rd_state == RD_IDLE) && !lsu_rd_req_valid && !ifu_rd_hazard;

    // The optional shared L2 observes only aligned four-word RAM reads.
    // Writes always reach the bus. Keep their entire line out of L2 until
    // completion, including any fill already in progress when a write starts.
    wire lookup_hit, replay;
    wire [31:0] replay_word;
    wire replay_last;
    wire return_valid = (rd_state == RD_DATA) && (replay || rvalid);
    wire return_last = replay ? replay_last : rlast;
    wire [31:0] return_data = replay ? replay_word : rdata;
    wire [1:0] return_resp = replay ? 2'b00 : rresp;

    generate if (L2_INDEX_BITS > 0) begin : g_l2
        localparam N = 1 << L2_INDEX_BITS;
        localparam T = 28 - L2_INDEX_BITS;
        reg [N-1:0] valid;
        // Stripe consecutive 16-byte lines. Retain a nonempty row address
        // for the tiny instances used by the standalone testbench.
        localparam BANK_BITS = L2_INDEX_BITS >= 3 ? 2 : L2_INDEX_BITS-1;
        localparam ROW_BITS = L2_INDEX_BITS - BANK_BITS;
        localparam BANKS = 1 << BANK_BITS;
        wire [L2_INDEX_BITS-1:0] index = rd_addr_q[L2_INDEX_BITS+3:4];
        wire [T-1:0] tag = rd_addr_q[31:L2_INDEX_BITS+4];
        wire [L2_INDEX_BITS-1:0] wr_index = lsu_wr_addr[L2_INDEX_BITS+3:4];
        wire write_start = lsu_wr_req_valid && lsu_wr_req_ready;
        wire conflict = (write_start && lsu_wr_addr[31:4] == rd_addr_q[31:4]) ||
                        (wr_busy && wr_addr_q[31:4] == rd_addr_q[31:4]);
        wire eligible = rd_addr_q[31:28] == 4'h8 && rd_addr_q[3:0] == 0 &&
                        rd_len_q == 3 && rd_size_q == 2;
        wire [127+T:0] bank_out [0:BANKS-1];
        wire [ROW_BITS-1:0] row = index[L2_INDEX_BITS-1:BANK_BITS];
        localparam SEL_BITS = BANK_BITS == 0 ? 1 : BANK_BITS;
        wire [SEL_BITS-1:0] bank = BANK_BITS == 0 ? 0 : index[SEL_BITS-1:0];
        wire [127:0] line_q;
        wire [T-1:0] tag_q;
        reg [95:0] fill;
        reg [1:0] beat;
        reg from_l2, discard;
        assign lookup_hit = eligible && valid[index] && tag_q == tag;
        assign replay = from_l2;
        assign replay_word = line_q[32*beat+:32];
        assign replay_last = beat == 3;

        // Tag and payload share an address. Only one bank is enabled.
        wire install = return_valid && !from_l2 && eligible && rlast && beat == 3 &&
                       !discard && !conflict && rresp == 0;
        genvar b;
        for (b=0; b<BANKS; b=b+1) begin : banks
            exn_sram_bank #(.ADDR_BITS(ROW_BITS), .WIDTH(128+T)) store (
                .clk(clk), .en((rd_state == RD_LOOK || install) && bank == b),
                .we(install), .addr(row), .wdata({tag,rdata,fill}), .rdata(bank_out[b]));
        end
        assign {tag_q,line_q} = bank_out[bank];

        always @(posedge clk) begin
            if (rst) begin
                valid <= {N{1'b0}};
                from_l2 <= 0;
                beat <= 0;
                discard <= 0;
            end else begin
                if (rd_state == RD_LOOK) begin
                    beat <= 0;
                    discard <= conflict;
                end else if (conflict) discard <= 1;
                if (rd_state == RD_ADDR) from_l2 <= lookup_hit;
                if (return_valid) begin
                    beat <= beat + 1'b1;
                    if (return_last) from_l2 <= 0;
                    if (!from_l2 && eligible) begin
                        if (rresp != 0) discard <= 1;
                        if (beat != 3) fill[32*beat+:32] <= rdata;
                        if (install) valid[index] <= 1;
                    end
                end
                // Conservative invalidation also drops an alias at this index.
                if (write_start && lsu_wr_addr[31:28] == 4'h8) valid[wr_index] <= 0;
                if (invalidate_l2) begin
                    valid <= {N{1'b0}};
                    discard <= 1;
                end
            end
        end
    end else begin : g_bypass
        wire unused_invalidate = invalidate_l2;
        assign lookup_hit = 0;
        assign replay = 0;
        assign replay_word = 0;
        assign replay_last = 0;
    end endgenerate

    assign arvalid           = (rd_state == RD_ADDR) && !lookup_hit;
    assign araddr            = rd_addr_q;
    assign arlen             = rd_len_q;
    assign arsize            = rd_size_q;
    assign rready            = (rd_state == RD_DATA) && !replay;

    assign ifu_resp_valid    = return_valid && !rd_owner_lsu;
    assign ifu_resp_last     = return_last;
    assign ifu_rdata         = return_data;
    assign ifu_resp          = return_resp;

    assign lsu_rd_resp_valid = return_valid && rd_owner_lsu;
    assign lsu_rd_resp_last  = return_last;
    assign lsu_rd_rdata      = return_data;
    assign lsu_rd_resp       = return_resp;

    // Write channel
    assign lsu_wr_req_ready  = (wr_state == WR_IDLE);
    assign awvalid           = (wr_state == WR_ACTIVE) && !aw_done;
    assign awaddr            = wr_addr_q;
    assign awlen             = wr_len_q;
    assign awsize            = wr_size_q;
    assign wvalid            = (wr_state == WR_ACTIVE) && !w_done && lsu_wr_wvalid;
    assign wdata             = lsu_wr_wdata;
    assign wstrb             = lsu_wr_wstrb;
    assign wlast             = lsu_wr_wlast;
    assign lsu_wr_wready     = (wr_state == WR_ACTIVE) && !w_done && wready;
    assign bready            = (wr_state == WR_RESP);
    assign lsu_wr_bvalid     = (wr_state == WR_RESP) && bvalid;
    assign lsu_wr_bresp      = bresp;

    always @(posedge clk) begin
        if (rst) begin
            rd_state     <= RD_IDLE;
            rd_owner_lsu <= 1'b0;
            rd_addr_q    <= 32'b0;
            rd_len_q     <= 8'b0;
            rd_size_q    <= 3'd2;

            wr_state     <= WR_IDLE;
            wr_addr_q    <= 32'b0;
            wr_len_q     <= 8'b0;
            wr_size_q    <= 3'd2;
            aw_done      <= 1'b0;
            w_done       <= 1'b0;
        end else begin
            // Independent Read FSM
            case (rd_state)
                RD_IDLE: begin
                    if (lsu_rd_req_valid && !lsu_rd_hazard) begin
                        rd_owner_lsu <= 1'b1;
                        rd_addr_q    <= lsu_rd_addr;
                        rd_len_q     <= lsu_rd_len;
                        rd_size_q    <= lsu_rd_size;
                        rd_state     <= L2_INDEX_BITS > 0 ? RD_LOOK : RD_ADDR;
                    end else if (ifu_req_valid && !lsu_rd_req_valid && !ifu_rd_hazard) begin
                        rd_owner_lsu <= 1'b0;
                        rd_addr_q    <= ifu_addr;
                        rd_len_q     <= ifu_len;
                        rd_size_q    <= 3'd2;
                        rd_state     <= L2_INDEX_BITS > 0 ? RD_LOOK : RD_ADDR;
                    end
                end
                RD_LOOK: rd_state <= RD_ADDR;
                RD_ADDR: if (lookup_hit || (arvalid && arready)) rd_state <= RD_DATA;
                RD_DATA: if (return_valid && return_last) rd_state <= RD_IDLE;
                default: rd_state <= RD_IDLE;
            endcase

            // Independent Write FSM
            case (wr_state)
                WR_IDLE: begin
                    if (lsu_wr_req_valid) begin
                        wr_addr_q <= lsu_wr_addr;
                        wr_len_q  <= lsu_wr_len;
                        wr_size_q <= lsu_wr_size;
                        aw_done   <= 1'b0;
                        w_done    <= 1'b0;
                        wr_state  <= WR_ACTIVE;
                    end
                end
                WR_ACTIVE: begin
                    if (awvalid && awready) aw_done <= 1'b1;
                    if (wvalid && wready && wlast) w_done <= 1'b1;
                    if ((aw_done || (awvalid && awready)) &&
                        (w_done  || (wvalid && wready && wlast)))
                        wr_state <= WR_RESP;
                end
                WR_RESP: if (bvalid && bready) wr_state <= WR_IDLE;
                default: wr_state <= WR_IDLE;
            endcase
        end
    end
endmodule
