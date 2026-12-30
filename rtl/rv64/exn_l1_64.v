// Physically indexed/tagged, 4/8/16 KiB per array. Separate instances for I and D.
// Reads are synchronous. A fill replaces one complete 64-bit beat.
module exn_l1_64 #(parameter INDEX_BITS=10)(
    input clk, clear, lookup, fill,
    input [63:3] addr,
    input [63:0] data,
    output [63:0] word,
    output hit
);
    localparam TAG_BITS=61-INDEX_BITS;
    wire [INDEX_BITS-1:0] idx=addr[INDEX_BITS+2:3];
    wire en=lookup || fill;
    reg [(1<<INDEX_BITS)-1:0] valid;
    reg [TAG_BITS-1:0] expected;
    reg live;
    wire [TAG_BITS-1:0] tag;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [63-TAG_BITS:0] pad;
    /* verilator lint_on UNUSEDSIGNAL */
    exn_sram_bank #(INDEX_BITS,32) data_lo(clk,en,fill,idx,data[31:0],word[31:0]);
    exn_sram_bank #(INDEX_BITS,32) data_hi(clk,en,fill,idx,data[63:32],word[63:32]);
    exn_sram_bank #(INDEX_BITS,32) tag_lo(clk,en,fill,idx,addr[INDEX_BITS+34:INDEX_BITS+3],tag[31:0]);
    exn_sram_bank #(INDEX_BITS,32) tag_hi(clk,en,fill,idx,{{(64-TAG_BITS){1'b0}},addr[63:INDEX_BITS+35]},{pad,tag[TAG_BITS-1:32]});
    always @(posedge clk) begin
        if(clear) valid<=0;
        else if(fill) valid[idx]<=1;
        if(lookup) begin
            live<=valid[idx];
            expected<=addr[63:INDEX_BITS+3];
        end
    end
    assign hit=live && expected==tag;
endmodule
