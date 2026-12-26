module exn_regfile (
    input         clk,
    input  [4:0]  waddr,
    input  [31:0] wdata,
    input         wen,
    input  [4:0]  raddr1,
    input  [4:0]  raddr2,
    output [31:0] rdata1,
    output [31:0] rdata2,
    output [31:0] debug_a0
);
    reg [31:0] rf [0:31];

`ifndef SYNTHESIS
    integer i;
    initial begin
        for (i = 0; i < 32; i = i + 1) rf[i] = 32'b0;
    end
`endif

    genvar row;
    generate for (row = 1; row < 32; row = row + 1) begin : write_row
        always @(posedge clk) begin
            if (wen && (waddr == row[4:0])) rf[row] <= wdata;
        end
    end endgenerate

    reg [31:0] read1, read2;
    integer j;
    always @(*) begin
        read1 = 32'b0;
        read2 = 32'b0;
        for (j = 1; j < 32; j = j + 1) begin
            read1 = read1 | (rf[j] & {32{raddr1 == j[4:0]}});
            read2 = read2 | (rf[j] & {32{raddr2 == j[4:0]}});
        end
    end

    assign rdata1   = read1;
    assign rdata2   = read2;
    assign debug_a0 = rf[10];
endmodule
