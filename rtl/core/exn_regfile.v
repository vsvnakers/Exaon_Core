module exn_regfile #(parameter XLEN = 32) (
    input         clk,
    input  [4:0]  waddr,
    input  [XLEN-1:0] wdata,
    input         wen,
    input  [4:0]  raddr1,
    input  [4:0]  raddr2,
    output [XLEN-1:0] rdata1,
    output [XLEN-1:0] rdata2,
    input  [4:0]  waddr2,
    input  [XLEN-1:0] wdata2,
    input         wen2,
    input  [4:0]  raddr3,
    input  [4:0]  raddr4,
    output [XLEN-1:0] rdata3,
    output [XLEN-1:0] rdata4,
    output [XLEN-1:0] debug_a0
);
    reg [XLEN-1:0] rf [0:31];

`ifndef SYNTHESIS
    integer i;
    initial begin
        for (i = 0; i < 32; i = i + 1) rf[i] = {XLEN{1'b0}};
    end
`endif

    genvar row;
    generate for (row = 1; row < 32; row = row + 1) begin : write_row
        always @(posedge clk) begin
            if (wen2 && (waddr2 == row[4:0])) rf[row] <= wdata2;
            else if (wen && (waddr == row[4:0])) rf[row] <= wdata;
        end
    end endgenerate

    // Commit-to-read bypass for the four simultaneous operand reads.
    wire [XLEN-1:0] visible [0:31];
    assign visible[0] = {XLEN{1'b0}};
    generate for (row = 1; row < 32; row = row + 1) begin : bypass
        assign visible[row] = wen2 && waddr2 == row[4:0] ? wdata2 :
                              wen && waddr == row[4:0] ? wdata : rf[row];
    end endgenerate
    assign rdata1 = visible[raddr1];
    assign rdata2 = visible[raddr2];
    assign rdata3 = visible[raddr3];
    assign rdata4 = visible[raddr4];
    assign debug_a0 = rf[10];
endmodule
