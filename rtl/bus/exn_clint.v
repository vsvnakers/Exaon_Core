module exn_clint #(
    parameter [15:0] BASE_HI   = 16'h0200,
    parameter        MTIME_DIV = 1
)(
    input             clk,
    input             rst,
    input             arvalid,
    output            arready,
    input      [31:0] araddr,
    output reg        rvalid,
    input             rready,
    output reg [31:0] rdata,
    output reg [1:0]  rresp,
    input             awvalid,
    output            awready,
    input      [31:0] awaddr,
    input             wvalid,
    output            wready,
    input      [31:0] wdata,
    input      [3:0]  wstrb,
    output            sw_irq,
    output            timer_irq,
    output     [63:0] mtime_out,
    output reg        bvalid,
    input             bready,
    output reg [1:0]  bresp
);
    localparam [15:0] OFF_MSIP        = 16'h0000;
    localparam [15:0] OFF_MTIMECMP_LO = 16'h4000;
    localparam [15:0] OFF_MTIMECMP_HI = 16'h4004;
    localparam [15:0] OFF_MTIME_LO    = 16'hbff8;
    localparam [15:0] OFF_MTIME_HI    = 16'hbffc;

    reg        msip;
    reg [63:0] mtime;
    reg [63:0] mtimecmp;
    reg [7:0]  div_cnt;

    wire ar_hit = (araddr[31:16] == BASE_HI);
    wire aw_hit = (awaddr[31:16] == BASE_HI);

    assign sw_irq    = msip;
    assign timer_irq = (mtime >= mtimecmp);
    assign mtime_out = mtime;
    assign arready   = !rvalid;
    assign awready   = wvalid && !bvalid;
    assign wready    = awvalid && !bvalid;

    always @(posedge clk) begin
        if (rst) begin
            msip     <= 1'b0;
            mtime    <= 64'b0;
            mtimecmp <= 64'hffff_ffff_ffff_ffff;
            div_cnt  <= 8'd0;
            rvalid   <= 1'b0;
            rdata    <= 32'b0;
            rresp    <= 2'b00;
            bvalid   <= 1'b0;
            bresp    <= 2'b00;
        end else begin
            if (MTIME_DIV <= 1) begin
                mtime <= mtime + 64'd1;
            end else if (div_cnt == (MTIME_DIV[7:0] - 8'd1)) begin
                div_cnt <= 8'd0;
                mtime   <= mtime + 64'd1;
            end else begin
                div_cnt <= div_cnt + 8'd1;
            end

            if (rvalid && rready)
                rvalid <= 1'b0;

            if (arvalid && arready) begin
                rvalid <= 1'b1;
                if (ar_hit) begin
                    case (araddr[15:0])
                        OFF_MSIP:        begin rdata <= {31'b0, msip};   rresp <= 2'b00; end
                        OFF_MTIME_LO:    begin rdata <= mtime[31:0];     rresp <= 2'b00; end
                        OFF_MTIME_HI:    begin rdata <= mtime[63:32];    rresp <= 2'b00; end
                        OFF_MTIMECMP_LO: begin rdata <= mtimecmp[31:0];  rresp <= 2'b00; end
                        OFF_MTIMECMP_HI: begin rdata <= mtimecmp[63:32]; rresp <= 2'b00; end
                        default:         begin rdata <= 32'b0;           rresp <= 2'b00; end
                    endcase
                end else begin
                    rdata <= 32'b0;
                    rresp <= 2'b11;
                end
            end

            if (awvalid && wvalid && !bvalid) begin
                if (aw_hit && (awaddr[15:0] == OFF_MSIP)) begin
                    if (wstrb[0]) msip <= wdata[0];
                    bresp <= 2'b00;
                end else if (aw_hit && (awaddr[15:0] == OFF_MTIMECMP_LO)) begin
                    if (wstrb[0]) mtimecmp[7:0]   <= wdata[7:0];
                    if (wstrb[1]) mtimecmp[15:8]  <= wdata[15:8];
                    if (wstrb[2]) mtimecmp[23:16] <= wdata[23:16];
                    if (wstrb[3]) mtimecmp[31:24] <= wdata[31:24];
                    bresp <= 2'b00;
                end else if (aw_hit && (awaddr[15:0] == OFF_MTIMECMP_HI)) begin
                    if (wstrb[0]) mtimecmp[39:32] <= wdata[7:0];
                    if (wstrb[1]) mtimecmp[47:40] <= wdata[15:8];
                    if (wstrb[2]) mtimecmp[55:48] <= wdata[23:16];
                    if (wstrb[3]) mtimecmp[63:56] <= wdata[31:24];
                    bresp <= 2'b00;
                end else if (aw_hit) begin
                    bresp <= 2'b00;
                end else begin
                    bresp <= 2'b10;
                end
                bvalid <= 1'b1;
            end

            if (bvalid && bready)
                bvalid <= 1'b0;
        end
    end
endmodule
