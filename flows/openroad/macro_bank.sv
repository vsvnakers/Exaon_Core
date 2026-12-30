// Single synchronous read or masked write. Pad partial words and shallow banks.
module macro_bank #(parameter A=8, W=32)(
    input clk, en, we, input [A-1:0] addr,
    input [W-1:0] data, mask, output [W-1:0] q
);
    localparam ROWS=(1<<A)+255;
    localparam N=ROWS/256, B=(W+31)/32;
    wire [B*32-1:0] d=data, m=mask;
    wire [B*32-1:0] out[0:N-1];
    wire [7:0] low=addr;
    wire [A-1:0] high={8'b0,addr}>>8;
    reg [A-1:0] select;
    always @(posedge clk) if(en && !we) select<=high;
    for(genvar i=0;i<N;i++) begin
        for(genvar j=0;j<B;j++) begin
            fakeram45_256x32 ram(.clk(clk),.ce_in(en && high==i),.we_in(we),
                .addr_in(low),.wd_in(d[32*j+:32]),.w_mask_in(m[32*j+:32]),.rd_out(out[i][32*j+:32]));
        end
    end
    assign q=N==1 ? out[0] : out[select];
endmodule
