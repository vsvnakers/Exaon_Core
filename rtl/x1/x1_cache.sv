// Physically addressed, four-way L1s. One read ID, ordered AXI responses.
// Misses to a common line merge. The scheduler replays waiters on refill.
// Speculative reads are permitted only inside the configured RAM aperture.
module x1_cache import x1_pkg::*; #(
    parameter int LD=2, M=16, INDEX=8,
    parameter bit PREFETCH=1,
    parameter word_t BASE=64'h80000000, LIMIT=64'h80400000
)(
    input logic clk,rst,invalidate,
    input logic fetch,
    input word_t fetch_pc,fetch_next,
    output logic ihit,ierror,
    output logic [511:0] instruction,
    input logic [LD-1:0] load,
    input word_t addr[LD],early_addr[LD],
    input logic [LD-1:0] prepare,
    output word_t data[LD],
    output logic [LD-1:0] hit,joined,
    output logic refill,failure,
    output logic [63:6] completed,
    input logic store_ok,
    input word_t store_addr,store_value,
    input logic [7:0] strb,
`ifdef EXN_X1_SYSTEM
    output logic read_code,
`endif
    output logic arvalid,rready,
    output word_t araddr,
    input logic arready,rvalid,rlast,
    input logic [1:0] rresp,
    input logic [4:0] rid,
    input word_t rdata,
    output logic [7:0] outstanding,
    output logic conflict
);
    localparam int S=1<<INDEX, B=$clog2(M);
    typedef logic [63:6] line_t;
    // Both lookups are range checked. The constant upper prefix of
    // the RAM aperture can be omitted from each physical tag.
    localparam int HIGH=$clog2({1'b0,BASE^(LIMIT-1)}+65'd1);
    localparam int TOP=
`ifdef EXN_X1_SYSTEM
        64;
`else
        HIGH>6+INDEX ? HIGH : 7+INDEX;
`endif
    typedef logic [TOP-1:6+INDEX] tag_t;
    typedef logic [INDEX-1:0] index_t;
    typedef struct packed {logic code; line_t line;} request_t;
    logic [S-1:0] iv[4],dv[4];
    logic [3:0] imatch,ahead_match,iread;
    logic [LD-1:0] dmatch[4];
    logic [511:0] idata[4],fill_data;
    index_t iset,fill_set;
    logic [1:0] inext[S],dnext[S];
    request_t req[M];
    logic [M-1:0] live,killed;
    logic [B-1:0] oldest,send,last;
    logic [B:0] unsent,used;
    logic [2:0] beat;
    logic [447:0] partial;
    logic bad;
    wire [511:0] incoming={rdata,partial};
    wire finish=rvalid && rready && (rlast || beat==7);
    wire err=bad || |rid || |rresp || !rlast || beat!=7;
    wire code=req[oldest].code;
    assign completed=req[oldest].line;
    wire store_ram=store_ok && store_addr>=BASE && store_addr<LIMIT;
    wire collide=store_ram && completed==store_addr[63:6];
    wire drop=killed[oldest] || (code ? invalidate : collide);
    assign refill=finish && !code;
    assign failure=refill && err && !drop;
    assign outstanding=8'(used);
`ifdef EXN_X1_SYSTEM
    assign read_code=req[send].code;
`endif
    assign arvalid=unsent!=0;
    assign araddr={req[send].line,6'b0};
    assign rready=used!=unsent;
    wire sent=arvalid && arready;
    wire fetch_ram=(fetch_pc>=BASE && fetch_pc<LIMIT)
`ifdef EXN_X1_SYSTEM
        || fetch_pc[63:12]==52'h1
`endif
        ;
    wire [63:6] iline=fetch_pc[63:6];
    wire [63:6] ahead=iline+1'b1;
    wire [INDEX-1:0] ix=index_t'(iline),sx=index_t'(store_addr[63:6]);
    wire [INDEX-1:0] fx=index_t'(completed);
    logic prehit;
    wire present=|imatch;
    always_comb begin
        ihit=0; instruction=0; prehit=0;
        for(int k=0;k<4;k++) begin
            if(imatch[k] && (iread[k] ? iset : fill_set)==ix) begin
                instruction=iread[k] ? idata[k] : fill_data; ihit=1;
            end
            if(ahead_match[k]) prehit=1;
        end
    end
    assign ierror=fetch && (!fetch_ram || (finish && code && !drop && err && completed==iline));
    // Rotate the eight words of a line by its set. Adjacent lines
    // accessed at a fixed offset use different single-read data banks.
    function automatic logic [2:0] bank_index(input word_t a);
        return a[5:3]^a[8:6];
    endfunction
    logic [LD-1:0] grant;
    logic bank_conflict;
    logic [LD-1:0] resident;
    assign conflict=bank_conflict || |(resident & ~hit);
    index_t read_set[8],selected[8];
    logic [7:0] readable[4];
    // Match the EX load port order. A contested port can serve every
    // request to the selected row. The others must retry in the IQ.
    always_comb begin
        for(int b=0;b<8;b++) read_set[b]=0;
        for(int j=LD-1;j>=0;j--) if(prepare[j])
            read_set[bank_index(early_addr[j])]=early_addr[j][INDEX+5:6];
    end
    always_ff @(posedge clk) begin
        for(int b=0;b<8;b++) selected[b]<=read_set[b];
        iset<=fetch_next[INDEX+5:6];
        if(finish && code) begin fill_set<=fx; fill_data<=incoming; end
    end
    word_t bank_word[4][8];
    always_comb begin : bank_requests
        grant=load; bank_conflict=0;
        for(int j=0;j<LD;j++) begin
            for(int k=0;k<j;k++)
                if(grant[k] && load[j] && bank_index(addr[k])==bank_index(addr[j]) &&
                   addr[k][63:3]!=addr[j][63:3]) begin
                    grant[j]=0; bank_conflict=1;
                end
        end
    end
    always_comb begin : lookup
        hit=0; resident=0;
        for(int j=0;j<LD;j++) begin
            data[j]=0;
            for(int k=0;k<4;k++) begin
                if(grant[j] && dmatch[k][j]) begin
                    resident[j]=1;
                    if(readable[k][bank_index(addr[j])] &&
                       selected[bank_index(addr[j])]==addr[j][INDEX+5:6]) begin
                        hit[j]=1;
                        data[j]=bank_word[k][bank_index(addr[j])];
                    end
                end
            end
        end
    end
    logic [LD-1:0] pending;
    logic ip,pp,allocate;
    request_t append;
    always_comb begin
        ip=0; pp=0; pending=0;
        for(int k=0;k<M;k++) if(live[k]) begin
            if(req[k].code) begin
                if(req[k].line==iline) ip=1;
                if(req[k].line==ahead) pp=1;
            end else
                for(int j=0;j<LD;j++) if(req[k].line==addr[j][63:6]) pending[j]=1;
        end
        joined='0; allocate=0; append='0;
        if(fetch && fetch_ram && !present && !ip && !live[last] && !invalidate) begin
            allocate=1; append={1'b1,iline};
        end
        for(int j=0;j<LD;j++) if(grant[j] && !resident[j] &&
                !(refill && completed==addr[j][63:6]) &&
                !(store_ram && store_addr[63:6]==addr[j][63:6])) begin
            if(!pending[j] && !allocate && !live[last]) begin
                allocate=1; append={1'b0,addr[j][63:6]};
            end
            joined[j]=pending[j] || (allocate && !append.code && append.line==addr[j][63:6]);
        end
        if(PREFETCH && !allocate && fetch && ihit && !prehit && !pp && !invalidate &&
           fetch_pc[11:6]!=63 && used<2 && {ahead,6'b0}<LIMIT) begin
            allocate=1; append={1'b1,ahead};
        end
    end
    // A write racing a fill poisons the old line, including partially
    // received refills. The load reissues after the B response.
    always_ff @(posedge clk) begin
        if(rst) begin
            oldest<=0; send<=0; last<=0; live<=0; killed<=0;
            unsent<=0; used<=0; beat<=0; bad<=0;
        end else begin
            for(int k=0;k<M;k++) if(live[k] && (req[k].code ? invalidate :
                store_ram && req[k].line==store_addr[63:6])) killed[k]<=1;
            if(allocate) begin
                req[last]<=append; last<=last+1'b1; live[last]<=1; killed[last]<=0;
            end
            if(sent) send<=send+1'b1;
            unsent<=unsent+(B+1)'(allocate)-(B+1)'(sent);
            used<=used+(B+1)'(allocate)-(B+1)'(finish);
            if(rready && rvalid) begin
                if(beat!=7) partial[beat*64+:64]<=rdata;
                bad<=!finish && (bad || |rid || |rresp);
                beat<=finish ? 0 : beat+1'b1;
                if(finish) begin oldest<=oldest+1'b1; live[oldest]<=0; end
            end
        end
    end
    wire [1:0] iw=iv[0][fx] ? inext[fx] : 0;
    wire [1:0] dw=dv[0][fx] ? dnext[fx] : 0;
    wire [3:0] install,update;
    for(genvar k=0;k<4;k++) begin : data_ways
        tag_t it[S],dt[S];
        wire write_i=finish && code && !drop && !err && iw==2'(k);
        assign imatch[k]=iv[k][ix] && it[ix]==iline[TOP-1:INDEX+6];
        assign ahead_match[k]=iv[k][index_t'(ahead)] && it[index_t'(ahead)]==ahead[TOP-1:INDEX+6];
        for(genvar j=0;j<LD;j++) begin : tags
            assign dmatch[k][j]=dv[k][addr[j][INDEX+5:6]] &&
                dt[addr[j][INDEX+5:6]]==addr[j][TOP-1:INDEX+6];
        end
        always_ff @(posedge clk) begin
            iread[k]<=!write_i;
            if(write_i) it[fx]<=completed[TOP-1:INDEX+6];
            if(install[k]) dt[fx]<=completed[TOP-1:INDEX+6];
        end
        x1_sram #(.A(INDEX),.W(512)) lines(.clk,.ra(fetch_next[INDEX+5:6]),
            .wa(fx),.bytes({64{write_i}}),.d(incoming),.q(idata[k]));
        assign install[k]=refill && !drop && !err && dw==2'(k);
        assign update[k]=store_ram && dv[k][sx] && dt[sx]==store_addr[TOP-1:INDEX+6];
        for(genvar b=0;b<8;b++) begin : banks
            wire [2:0] offset=3'(b)^fx[2:0];
            wire [7:0] enables=install[k] ? 8'hff :
                update[k] && bank_index(store_addr)==3'(b) ? strb : 0;
            wire index_t index=install[k] ? fx : sx;
            wire word_t payload=install[k] ? incoming[64*offset+:64] : store_value;
            always_ff @(posedge clk) readable[k][b]<=!(|enables);
            x1_sram #(.A(INDEX)) words(.clk,.ra(read_set[b]),.wa(index),
                .bytes(enables),.d(payload),.q(bank_word[k][b]));
        end
    end
    always_ff @(posedge clk) begin
        for(int k=0;k<4;k++) begin
            if(rst || invalidate) iv[k]<='0;
            else if(finish && code && !drop && !err && iw==k[1:0]) begin
                iv[k][fx]<=1;
                inext[fx]<=iw+1'b1;
            end
            if(rst) dv[k]<='0;
            else begin
                // Refills own the write port. If a committed write hits
                // a different set in that same way, discard the old line.
                // The write-through transaction already updated RAM.
                if(install[k]) begin
                    if(update[k] && sx!=fx) dv[k][sx]<=0;
                    dv[k][fx]<=1;
                    dnext[fx]<=dw+1'b1;
                end
            end
        end
    end
endmodule
