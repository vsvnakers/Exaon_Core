// Two-way, physically tagged 32-byte lines. INDEX_BITS denotes log2 of
// total 64-bit words, so changing associativity does not change capacity.
// A partial fill invalidates the victim. Only the last good beat publishes
// the new tag. Write-through hits replace one merged beat with last=1.
module exn_l1_64 #(parameter INDEX_BITS=10)(
    input clk, clear, lookup, fill, last, way,
    input [63:3] addr,
    input [63:0] data,
    output [63:0] word,
    output hit, selected
);
    localparam SET_BITS=INDEX_BITS-3, SETS=1<<SET_BITS;
    localparam TAG_BITS=59-SET_BITS;
    wire [SET_BITS-1:0] idx=addr[SET_BITS+4:5];
    wire [SET_BITS+1:0] row={idx,addr[4:3]};
    wire [TAG_BITS-1:0] tag=addr[63:SET_BITS+5];
    reg [SET_BITS-1:0] prev;
    reg [TAG_BITS-1:0] expected;
    reg [SETS-1:0] lru;
    reg response;
    wire [1:0] live,match;
    wire [63:0] ways[0:1];
    genvar i;
    generate for(i=0;i<2;i=i+1) begin : bank
        reg [SETS-1:0] valid;
        reg present;
        wire wr=fill && way==i;
        wire en=lookup || wr;
        wire [TAG_BITS-1:0] stored;
        /* verilator lint_off UNUSEDSIGNAL */
        wire [63-TAG_BITS:0] pad;
        /* verilator lint_on UNUSEDSIGNAL */
        exn_sram_bank #(SET_BITS+2,32) data_lo(clk,en,wr,row,data[31:0],ways[i][31:0]);
        exn_sram_bank #(SET_BITS+2,32) data_hi(clk,en,wr,row,data[63:32],ways[i][63:32]);
        exn_sram_bank #(SET_BITS,32) tag_lo(clk,en,wr,idx,tag[31:0],stored[31:0]);
        exn_sram_bank #(SET_BITS,32) tag_hi(clk,en,wr,idx,{{(64-TAG_BITS){1'b0}},tag[TAG_BITS-1:32]},
                                            {pad,stored[TAG_BITS-1:32]});
        always @(posedge clk) begin
            if(clear) valid<=0;
            else if(wr) valid[idx]<=last;
            if(lookup) present<=valid[idx];
        end
        assign live[i]=present;
        assign match[i]=present && stored==expected;
    end endgenerate
    assign hit=response && |match;
    assign word=match[1] ? ways[1] : ways[0];
    assign selected=hit ? match[1] : live[0] && (!live[1] || lru[prev]);
    always @(posedge clk) begin
        response<=lookup && !clear;
        if(lookup) begin
            expected<=tag;
            prev<=idx;
        end
        if(fill && last) lru[idx]<=!way;
        else if(hit) lru[prev]<=!match[1];
    end
endmodule
