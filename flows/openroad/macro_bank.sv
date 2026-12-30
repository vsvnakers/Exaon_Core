// Single synchronous read or masked write. Pad partial words and shallow banks.
module macro_bank #(parameter A=8, W=32)(
    input clk, en, we, input [A-1:0] addr,
    input [W-1:0] data, mask, output [W-1:0] q
);
`ifdef X1_SRAM64
    // The translated profile has 64 sets. Avoid padding 3/4 of each macro.
    initial if(A!=6) $fatal(1,"X1_SRAM64 requires exactly 64 rows");
`endif
    localparam ROWS=(1<<A)+255;
    localparam N=ROWS/256, B=(W+31)/32;
    wire [B*32-1:0] d=data, m=mask;
    wire [B*32-1:0] out[0:N-1];
    wire [7:0] low=8'(addr);
    wire [A-1:0] high=addr>>8;
    reg [A-1:0] select;
    always @(posedge clk) if(en && !we) select<=high;
    for(genvar i=0;i<N;i++) begin
        for(genvar j=0;j<B;j++) begin
`ifdef X1_SRAM64
            fakeram45_64x32 ram(.clk(clk),.ce_in(en),.we_in(we),
                .addr_in(addr),.wd_in(d[32*j+:32]),.w_mask_in(m[32*j+:32]),.rd_out(out[i][32*j+:32]));
`else
            fakeram45_256x32 ram(.clk(clk),.ce_in(en && high==i),.we_in(we),
                .addr_in(low),.wd_in(d[32*j+:32]),.w_mask_in(m[32*j+:32]),.rd_out(out[i][32*j+:32]));
`endif
        end
    end
    if(N==1) assign q=out[0];
    else assign q=out[select[$clog2(N)-1:0]];
endmodule
