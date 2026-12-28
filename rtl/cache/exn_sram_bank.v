// Single-port synchronous RAM. The caller owns validity and holds the
// response by deasserting en. No reset loop over the data array.
module exn_sram_bank #(
    parameter ADDR_BITS = 8,
    parameter WIDTH = 32
)(
    input clk, en, we,
    input [ADDR_BITS-1:0] addr,
    input [WIDTH-1:0] wdata,
    output reg [WIDTH-1:0] rdata
);
    reg [WIDTH-1:0] mem [0:(1<<ADDR_BITS)-1];
    always @(posedge clk) begin
        if (en) begin
            if (we) mem[addr] <= wdata;
            else rdata <= mem[addr];
        end
    end
endmodule
