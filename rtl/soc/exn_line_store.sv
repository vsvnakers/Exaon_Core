// Four interleaved banks per way. 1R/1W per bank. Valid bits are
// separate so reset and multi-line DMA invalidation never clear payload RAM.
module exn_line_store #(parameter int INDEX=12, parameter bit TWO_WAY=0) (
    input logic clk, rst, inspect,
    input logic [27:0] lookup, fill, evict,
    input logic install, invalidate, invalidate_all,
    input logic [127:0] payload,
    output logic hit, output logic [127:0] data
);
    // Fold high line bits into the row, keeping consecutive lines in
    // different banks. The unmodified upper tag makes this reversible.
    function automatic logic [INDEX-1:0] index_of(input logic [27:0] addr);
        logic [INDEX-1:0] result;
        result=addr[INDEX-1:0];
        for (int i=INDEX; i<28; i++)
            result[2+(i-INDEX)%(INDEX-2)] ^= addr[i];
        index_of=result;
    endfunction
    wire [INDEX-1:0] rd_idx=index_of(lookup);
    wire [INDEX-1:0] wr_idx=index_of(fill);
    wire [INDEX-1:0] ev_idx=index_of(evict);
    localparam int ROWS=1<<(INDEX-2);
    localparam int BANKS=TWO_WAY ? 8 : 4;
    logic [BANKS-1:0] match;
    logic [1:0] bank;
    logic [27:INDEX] tag;
    always_ff @(posedge clk) if (inspect) begin
        bank<=lookup[1:0]; tag<=lookup[27:INDEX];
    end
    // Round-robin per set, advanced only on completed clean fills. Both
    // ways observe every snoop, including writes racing outstanding fills.
    logic [127:0] line[BANKS];
    wire pick;
    if (TWO_WAY) begin : replacement
        logic [3:0] choice;
        for (genvar j=0;j<4;j++) begin : bank_rr
            logic [ROWS-1:0] next_way;
            wire [INDEX-1:2] row=wr_idx[INDEX-1:2];
            always_ff @(posedge clk) begin
                if (rst || invalidate_all) next_way<='0;
                else if (install && fill[1:0]==j) next_way[row]<=~next_way[row];
            end
            assign choice[j]=next_way[row];
        end
        assign pick=choice[fill[1:0]];
    end else assign pick=0;
    for (genvar k=0;k<BANKS;k++) begin : banks
        localparam logic [1:0] b=k[1:0];
        wire allocate=install && pick==(k>=4);
        logic [ROWS-1:0] valid;
        logic [127:0] ram[ROWS];
        logic [27:INDEX] tags[ROWS];
        wire [INDEX-1:2] r=rd_idx[INDEX-1:2], w=wr_idx[INDEX-1:2];
        logic [27:INDEX] tag_q;
        logic valid_q;
        // Use a free tag read port to distinguish a DMA write from an
        // unrelated line at the same index. On a bank conflict the demand
        // lookup wins and the write conservatively invalidates that row.
        wire reading=inspect && lookup[1:0]==b;
        wire snoop=invalidate && evict[1:0]==b;
        wire [INDEX-1:2] e=ev_idx[INDEX-1:2];
        logic [INDEX-1:2] ev_row;
        logic [27:INDEX] ev_tag;
        logic pending;
        wire drop=pending && tag_q==ev_tag;
        always_ff @(posedge clk) begin
            pending<=!rst && !invalidate_all && snoop && !reading &&
                     !(allocate && wr_idx==ev_idx);
            if (snoop) begin
                ev_row<=e;
                ev_tag<=evict[27:INDEX];
            end
            if (reading || snoop) tag_q<=tags[reading ? r : e];
        end
        // Suppress same-row collisions rather than assuming a particular
        // SRAM macro's read-during-write semantics.
        always_ff @(posedge clk) if (reading) begin
            line[k]<=ram[r];
            valid_q<=valid[r] && !invalidate_all && !(drop && ev_row==r) &&
                !(allocate && wr_idx==rd_idx) &&
                !(invalidate && ev_idx==rd_idx);
        end
        assign match[k]=valid_q && tag_q==tag;
        always_ff @(posedge clk) begin
            if (rst || invalidate_all) valid<='0;
            else begin
                if (drop) valid[ev_row]<=0;
                if (allocate && fill[1:0]==b) begin
                    ram[w]<=payload;
                    tags[w]<=fill[27:INDEX];
                    valid[w]<=1;
                end
                if (snoop && reading) valid[e]<=0;
            end
        end
    end
    if (TWO_WAY) begin : choose
        wire first=match[{1'b0,bank}];
        assign hit=first || match[{1'b1,bank}];
        assign data=line[{!first,bank}];
    end else begin
        assign hit=match[bank];
        assign data=line[bank];
    end
endmodule
