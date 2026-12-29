// One synchronous, byte-masked read-or-write port per data-cache way.
module exn_data_bank #(parameter ADDR_BITS=10)(
    input clk, en,
    input [ADDR_BITS-1:0] addr,
    input [3:0] we,
    input [31:0] wdata,
    output reg [31:0] rdata
);
    reg [31:0] mem [0:(1<<ADDR_BITS)-1];
    integer i;
    always @(posedge clk) begin
        if (en) begin
            if (we == 0) rdata <= mem[addr];
            for (i=0; i<4; i=i+1)
                if (we[i]) mem[addr][8*i+:8] <= wdata[8*i+:8];
        end
    end
endmodule
