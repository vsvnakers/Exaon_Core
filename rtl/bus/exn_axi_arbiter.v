module exn_axi_arbiter (
    input         clk,
    input         rst,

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
    localparam [1:0] RD_IDLE = 2'd0, RD_ADDR = 2'd1, RD_DATA = 2'd2;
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

    assign arvalid           = (rd_state == RD_ADDR);
    assign araddr            = rd_addr_q;
    assign arlen             = rd_len_q;
    assign arsize            = rd_size_q;
    assign rready            = (rd_state == RD_DATA);

    assign ifu_resp_valid    = (rd_state == RD_DATA) && rvalid && !rd_owner_lsu;
    assign ifu_resp_last     = rlast;
    assign ifu_rdata         = rdata;
    assign ifu_resp          = rresp;

    assign lsu_rd_resp_valid = (rd_state == RD_DATA) && rvalid && rd_owner_lsu;
    assign lsu_rd_resp_last  = rlast;
    assign lsu_rd_rdata      = rdata;
    assign lsu_rd_resp       = rresp;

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
                        rd_state     <= RD_ADDR;
                    end else if (ifu_req_valid && !lsu_rd_req_valid && !ifu_rd_hazard) begin
                        rd_owner_lsu <= 1'b0;
                        rd_addr_q    <= ifu_addr;
                        rd_len_q     <= ifu_len;
                        rd_size_q    <= 3'd2;
                        rd_state     <= RD_ADDR;
                    end
                end
                RD_ADDR: if (arvalid && arready) rd_state <= RD_DATA;
                RD_DATA: if (rvalid && rready && rlast) rd_state <= RD_IDLE;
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
