// ORFS Nangate45 timing model for the 4/8 KiB instruction cache.
// Only used by measure.sh ic-sram with the optional CPU L2 disabled.
module exn_sram_bank #(parameter ADDR_BITS=8, WIDTH=32)(
    input clk, en, we, input [ADDR_BITS-1:0] addr,
    input [WIDTH-1:0] wdata, output [WIDTH-1:0] rdata
);
    wire [31:0] q0;
    wire hi = (addr >> 8) != 0;
    fakeram45_256x32 lo_ram(.clk(clk),.ce_in(en && !hi),.we_in(we),
        .addr_in(addr[7:0]),.wd_in(wdata),.w_mask_in(32'hffffffff),.rd_out(q0));
    generate if (ADDR_BITS==9) begin : wide
        reg select;
        always @(posedge clk) if (en && !we) select<=hi;
        wire [31:0] q1;
        fakeram45_256x32 hi_ram(.clk(clk),.ce_in(en && hi),.we_in(we),
            .addr_in(addr[7:0]),.wd_in(wdata),.w_mask_in(32'hffffffff),.rd_out(q1));
        assign rdata=select ? q1 : q0;
    end else assign rdata=q0;
    endgenerate
endmodule
