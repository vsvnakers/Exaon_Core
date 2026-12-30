// Physically addressed, four-way L1s. One read ID, ordered AXI responses.
// Misses to a common line merge. The scheduler replays waiters on refill.
// Speculative reads are permitted only inside the configured RAM aperture.
module x1_cache import x1_pkg::*; #(
    parameter int LD=2, M=16, INDEX=8, BANK_BITS=3,
    parameter bit PREFETCH=1,
    parameter word_t BASE=64'h80000000, LIMIT=64'h80400000
)(
    input logic clk,rst,invalidate,
    input logic fetch,
    input word_t fetch_pc,
    output logic ihit,ierror,
    output logic [511:0] instruction,
    input logic [LD-1:0] load,
    input word_t addr[LD],
    output word_t data[LD],
    output logic [LD-1:0] hit,joined,
    output logic refill,failure,
    output logic [63:6] completed,
    input logic store_ok,
    input word_t store_addr,store_value,
    input logic [7:0] strb,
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
    typedef logic [63:6+INDEX] tag_t;
    typedef logic [INDEX-1:0] index_t;
    typedef struct packed {logic code; line_t line;} request_t;
    logic [S-1:0] iv[4],dv[4];
    tag_t it[4][S],dt[4][S];
    logic [511:0] idata[4][S],ddata[4][S];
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
    assign arvalid=unsent!=0;
    assign araddr={req[send].line,6'b0};
    assign rready=used!=unsent;
    wire sent=arvalid && arready;
    wire fetch_ram=fetch_pc>=BASE && fetch_pc<LIMIT;
    wire [63:6] iline=fetch_pc[63:6];
    wire [63:6] ahead=iline+1'b1;
    wire [INDEX-1:0] ix=index_t'(iline),sx=index_t'(store_addr[63:6]);
    wire [INDEX-1:0] fx=index_t'(completed);
    logic prehit;
    always_comb begin
        ihit=0; instruction=0; prehit=0;
        for(int k=0;k<4;k++) begin
            if(iv[k][ix] && it[k][ix]==iline[63:6+INDEX]) begin
                instruction=idata[k][ix]; ihit=1;
            end
            if(iv[k][index_t'(ahead)] && it[k][index_t'(ahead)]==ahead[63:6+INDEX]) prehit=1;
        end
    end
    assign ierror=fetch && (!fetch_ram || (finish && code && !drop && err && completed==iline));
    logic [LD-1:0] grant;
    always_comb begin
        grant=load; hit='0; conflict=0;
        for(int j=0;j<LD;j++) begin
            data[j]=0;
            for(int k=0;k<j;k++)
                if(grant[k] && load[j] && addr[k][BANK_BITS+2:3]==addr[j][BANK_BITS+2:3]) begin
                    grant[j]=0; conflict=1;
                end
            for(int k=0;k<4;k++) begin
                if(grant[j] && dv[k][addr[j][INDEX+5:6]] &&
                   dt[k][addr[j][INDEX+5:6]]==addr[j][63:INDEX+6]) begin
                    hit[j]=1;
                    data[j]=ddata[k][addr[j][INDEX+5:6]][addr[j][5:3]*64+:64];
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
        if(fetch && fetch_ram && !ihit && !ip && !live[last] && !invalidate) begin
            allocate=1; append={1'b1,iline};
        end
        for(int j=0;j<LD;j++) if(grant[j] && !hit[j] &&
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
    always_ff @(posedge clk) begin
        for(int k=0;k<4;k++) begin
            if(rst || invalidate) iv[k]<='0;
            else if(finish && code && !drop && !err && iw==k[1:0]) begin
                iv[k][fx]<=1; it[k][fx]<=completed[63:INDEX+6]; idata[k][fx]<=incoming;
                inext[fx]<=iw+1'b1;
            end
            if(rst) dv[k]<='0;
            else begin
                if(store_ram && dv[k][sx] && dt[k][sx]==store_addr[63:INDEX+6])
                    for(int b=0;b<8;b++) if(strb[b])
                        ddata[k][sx][store_addr[5:3]*64+8*b+:8]<=store_value[8*b+:8];
                if(refill && !drop && !err && dw==k[1:0]) begin
                    dv[k][fx]<=1; dt[k][fx]<=completed[63:INDEX+6]; ddata[k][fx]<=incoming;
                    dnext[fx]<=dw+1'b1;
                end
            end
        end
    end
endmodule
