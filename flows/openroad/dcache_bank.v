// Nangate45 timing replacement for a synchronous, byte-enabled D-cache way.
module exn_data_bank #(parameter ADDR_BITS=10)(
    input clk, en, input [ADDR_BITS-1:0] addr, input [3:0] we,
    input [31:0] wdata, output [31:0] rdata
);
    localparam N = 1 << (ADDR_BITS-8);
    wire [31:0] q [0:N-1];
    reg [ADDR_BITS-9:0] select;
    always @(posedge clk) if (en && !(|we)) select <= addr[ADDR_BITS-1:8];
    genvar i;
    generate for (i=0; i<N; i=i+1) begin : blocks
        fakeram45_256x32 ram(.clk(clk), .ce_in(en && addr[ADDR_BITS-1:8]==i),
            .we_in(|we), .addr_in(addr[7:0]), .wd_in(wdata),
            .w_mask_in({{8{we[3]}},{8{we[2]}},{8{we[1]}},{8{we[0]}}}), .rd_out(q[i]));
    end endgenerate
    assign rdata=q[select];
endmodule
