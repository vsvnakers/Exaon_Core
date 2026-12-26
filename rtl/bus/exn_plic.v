module exn_plic (
    input             clk,
    input             rst,

    // AXI4 slave interface (mapped at 0x0c00_0000 .. 0x0fff_ffff)
    input             arvalid,
    output            arready,
    /* verilator lint_off UNUSEDSIGNAL */
    input      [31:0] araddr,
    /* verilator lint_on UNUSEDSIGNAL */
    output reg        rvalid,
    input             rready,
    output reg [31:0] rdata,
    output reg [1:0]  rresp,

    input             awvalid,
    output            awready,
    /* verilator lint_off UNUSEDSIGNAL */
    input      [31:0] awaddr,
    /* verilator lint_on UNUSEDSIGNAL */
    input             wvalid,
    output            wready,
    /* verilator lint_off UNUSEDSIGNAL */
    input      [31:0] wdata,
    input      [3:0]  wstrb,
    /* verilator lint_on UNUSEDSIGNAL */
    output reg        bvalid,
    input             bready,
    output reg [1:0]  bresp,

    // Interrupt source 1 (UART) -> Context 0 (M-mode) & Context 1 (S-mode)
    input             irq_src1,
    output            ext_irq_m,
    output            ext_irq_s
);
    // Minimal SiFive-compatible PLIC:
    //   0x000004 : source 1 priority (0..7)
    //   0x001000 : pending bits
    //   0x002000 : context 0 (M) enable
    //   0x002080 : context 1 (S) enable
    //   0x200000 : context 0 (M) priority threshold
    //   0x200004 : context 0 (M) claim / complete
    //   0x201000 : context 1 (S) priority threshold
    //   0x201004 : context 1 (S) claim / complete
    reg [2:0] prio1;
    reg       en_m, en_s;
    reg [2:0] thresh_m, thresh_s;
    reg       claimed;

    wire pending1   = irq_src1 && !claimed;
    wire active_m   = pending1 && en_m && (prio1 > thresh_m);
    wire active_s   = pending1 && en_s && (prio1 > thresh_s);

    assign ext_irq_m = active_m;
    assign ext_irq_s = active_s;

    assign arready = !rvalid;
    assign awready = wvalid && !bvalid;
    assign wready  = awvalid && !bvalid;

    wire [25:0] rd_off = araddr[25:0];
    wire [25:0] wr_off = awaddr[25:0];

    always @(posedge clk) begin
        if (rst) begin
            prio1    <= 3'd0;
            en_m     <= 1'b0;
            en_s     <= 1'b0;
            thresh_m <= 3'd0;
            thresh_s <= 3'd0;
            claimed  <= 1'b0;
            rvalid   <= 1'b0;
            rdata    <= 32'b0;
            rresp    <= 2'b00;
            bvalid   <= 1'b0;
            bresp    <= 2'b00;
        end else begin
            if (rvalid && rready)
                rvalid <= 1'b0;

            if (arvalid && arready) begin
                rvalid <= 1'b1;
                rresp  <= 2'b00;
                case (rd_off)
                    26'h000004: rdata <= {29'b0, prio1};
                    26'h001000: rdata <= {30'b0, pending1, 1'b0};
                    26'h002000: rdata <= {30'b0, en_m, 1'b0};
                    26'h002080: rdata <= {30'b0, en_s, 1'b0};
                    26'h200000: rdata <= {29'b0, thresh_m};
                    26'h200004: begin
                        if (active_m) begin
                            rdata   <= 32'd1;
                            claimed <= 1'b1;
                        end else begin
                            rdata   <= 32'd0;
                        end
                    end
                    26'h201000: rdata <= {29'b0, thresh_s};
                    26'h201004: begin
                        if (active_s) begin
                            rdata   <= 32'd1;
                            claimed <= 1'b1;
                        end else begin
                            rdata   <= 32'd0;
                        end
                    end
                    default: rdata <= 32'd0;
                endcase
            end

            if (bvalid && bready)
                bvalid <= 1'b0;

            if (awvalid && wvalid && !bvalid) begin
                bvalid <= 1'b1;
                bresp  <= 2'b00;
                case (wr_off)
                    26'h000004: prio1    <= wdata[2:0];
                    26'h002000: en_m     <= wdata[1];
                    26'h002080: en_s     <= wdata[1];
                    26'h200000: thresh_m <= wdata[2:0];
                    26'h200004: if (wdata == 32'd1) claimed <= 1'b0;
                    26'h201000: thresh_s <= wdata[2:0];
                    26'h201004: if (wdata == 32'd1) claimed <= 1'b0;
                    default: ;
                endcase
            end
        end
    end
endmodule
