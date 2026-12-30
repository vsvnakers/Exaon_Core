// Nangate45 mapping for each synchronous RV64 data/tag array.
module exn_sram_bank #(parameter ADDR_BITS=10, WIDTH=32)(
    input clk, en, we, input [ADDR_BITS-1:0] addr,
    input [WIDTH-1:0] wdata, output [WIDTH-1:0] rdata
);
    macro_bank #(.A(ADDR_BITS),.W(WIDTH)) mem(clk,en,we,addr,wdata,{WIDTH{1'b1}},rdata);
endmodule
