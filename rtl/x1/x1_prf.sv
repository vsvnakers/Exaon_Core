// A physical tag is {row, bank}. Each bank has two independently
// addressed reads, one write and a same-cycle result bypass. Equal reads
// multicast. Requests without a port are retried by the issue window.
module x1_prf #(
    parameter int T=8, K=4, N=16, NB=1<<K
)(
    input logic clk,rst,
    input logic [N-1:0] request,
    input logic [T-1:0] tag[N],
    output logic [N-1:0] grant,forward,
    output logic [63:0] value[N],
    input logic [NB-1:0] we,
    input logic [T-1:0] dest[NB],
    input logic [63:0] data[NB]
);
    typedef logic [T-K-1:0] row_t;
    logic [1:0][T-K-1:0] ra[NB];
    logic [1:0][63:0] result[NB];
    for(genvar b=0;b<NB;b++) begin : bank
        // Parallel priority masks keep a rejected request from sitting
        // on a serial path through the remaining read ports.
        logic [N-1:0] candidates,one,two,other;
        for(genvar j=0;j<N;j++) begin : candidate
            assign candidates[j]=request[j] && tag[j]!=0 && tag[j][K-1:0]==K'(b);
        end
        assign one=candidates & -candidates;
        assign other=candidates & (candidates-1'b1);
        assign two=other & -other;
        always_comb begin : arbitrate
            ra[b]=0;
            for(int j=0;j<N;j++) begin
                ra[b][0]|=tag[j][T-1:K] & {T-K{one[j]}};
                ra[b][1]|=tag[j][T-1:K] & {T-K{two[j]}};
            end
        end
        x1_prf_bank #(.ROW_BITS(T-K)) storage(
            .clk,.rst,.ra(ra[b]),.data(result[b]),.we(we[b]),
            .wa(dest[b][T-1:K]),.wd(data[b]));
    end
    // Decode each operand locally. A binary bank index driving a
    // 16:1 mux for each bit made the low tag bits high-fanout paths.
    for(genvar j=0;j<N;j++) begin : return_data
        wire row_t r=tag[j][T-1:K];
        wire [NB-1:0] bank_match,source_a,source_b,bypass;
        wire [63:0] payload[NB];
        for(genvar b=0;b<NB;b++) begin : routes
            assign bank_match[b]=tag[j]!=0 && tag[j][K-1:0]==K'(b);
            assign bypass[b]=bank_match[b] && we[b] && dest[b][T-1:K]==r;
            assign source_a[b]=bank_match[b] && !bypass[b] && ra[b][0]==r;
            assign source_b[b]=bank_match[b] && !bypass[b] && ra[b][1]==r;
            // If both ports read the same row their values are equal.
            assign payload[b]=({64{source_a[b]}} & result[b][0]) |
                              ({64{source_b[b]}} & result[b][1]) |
                              ({64{bypass[b]}} & data[b]);
        end
        assign forward[j]=|bypass;
        assign grant[j]=tag[j]==0 || |source_a || |source_b || forward[j];
        for(genvar i=0;i<64;i++) begin : merge
            wire [NB-1:0] bits;
            for(genvar b=0;b<NB;b++) assign bits[b]=payload[b][i];
            assign value[j][i]=|bits;
        end
    end
endmodule
