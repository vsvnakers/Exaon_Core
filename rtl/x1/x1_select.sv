// Class limits are applied before each cluster chooses the oldest
// eligible operations. pick also addresses the payload array in the core.
// Keep the registered slot IDs and valid bits at the RR boundary.
module x1_select #(
    parameter int W=8, B=8, IQ=48, LD=3, ST=2, MUL=2,
    parameter bit CLUSTER=1
)(
    input logic clk,clear,
    input logic [B-1:0] h,
    input logic [IQ-1:0] loads_wanted,stores_wanted,muls_wanted,divs_wanted,alu_wanted,skip_older,
    output logic [W-1:0] chosen,rr_valid,rr_ooo,
    output logic [B-1:0] pick[W],rr_slot[W]
);
    localparam int GROUPS=CLUSTER ? 2 : 1;
    typedef logic [B-1:0] rid_t;
    logic [W-1:0] picked_ooo;
    typedef logic [IQ-1:0] requests_t;
    requests_t loads,stores,muls,divs;
    x1_oldest #(.SIZE(IQ),.LIMIT(LD)) l(.request(loads_wanted),.grant(loads));
    x1_oldest #(.SIZE(IQ),.LIMIT(ST)) s(.request(stores_wanted),.grant(stores));
    x1_oldest #(.SIZE(IQ),.LIMIT(MUL)) m(.request(muls_wanted),.grant(muls));
    x1_oldest #(.SIZE(IQ),.LIMIT(1)) d(.request(divs_wanted),.grant(divs));
    wire requests_t candidates=alu_wanted | loads | stores | muls | divs;

    // Cluster by window offset first. Head parity only swaps the final
    // pair of outputs, keeping it off the request ranking tree.
    localparam int DEPTH=(IQ+GROUPS-1)/GROUPS;
    localparam int LANES=W/GROUPS;
    logic [W-1:0] found,skipped;
    rid_t selected[W];
    for(genvar g=0;g<GROUPS;g++) begin : select_cluster
        logic [DEPTH-1:0] mask;
        logic [LANES-1:0] rank_at[DEPTH+1];
        for(genvar k=0;k<DEPTH;k++) begin : requests
            if(k*GROUPS+g<IQ) assign mask[k]=candidates[k*GROUPS+g];
            else assign mask[k]=0;
        end
        x1_rank #(.SIZE(DEPTH),.LIMIT(LANES)) ranks(.request(mask),.prefix(rank_at));
        for(genvar n=0;n<LANES;n++) begin : port
            localparam int J=n*GROUPS+g;
            wire [DEPTH-1:0] take;
            for(genvar k=0;k<DEPTH;k++) begin : winner
                assign take[k]=rank_at[k+1][n] && !rank_at[k][n];
            end
            assign found[J]=|take;
            always_comb begin
                selected[J]=0; skipped[J]=0;
                for(int k=g;k<IQ;k+=GROUPS) if(take[k/GROUPS]) begin
                    selected[J]|=h+rid_t'(k);
                    skipped[J]|=skip_older[k];
                end
            end
            if(CLUSTER) begin : swap
                assign chosen[J]=h[0] ? found[J^1] : found[J];
                assign pick[J]=h[0] ? selected[J^1] : selected[J];
                assign picked_ooo[J]=h[0] ? skipped[J^1] : skipped[J];
            end else begin : single
                assign chosen[J]=found[J];
                assign pick[J]=selected[J];
                assign picked_ooo[J]=skipped[J];
            end
        end
    end
    always_ff @(posedge clk) begin
        if(clear) rr_valid<=0;
        else begin
            rr_valid<=chosen;
            rr_ooo<=picked_ooo;
            for(int j=0;j<W;j++) if(chosen[j]) rr_slot[j]<=pick[j];
        end
    end
endmodule

// prefix[k][n] means at least n+1 requests among the first k.
// Saturating unary counts replace a tree of full-width binary adders.
// Each level combines two adjacent non-overlapping ranges.
module x1_rank #(parameter int SIZE=48, LIMIT=3)(
    input logic [SIZE-1:0] request,
    output logic [LIMIT-1:0] prefix[SIZE+1]
);
    function automatic logic [LIMIT-1:0] merge_counts(input logic [LIMIT-1:0] a,b);
        merge_counts=a|b;
        for(int n=1;n<LIMIT;n++)
            for(int j=0;j<n;j++) merge_counts[n]|=a[j] && b[n-1-j];
    endfunction
    always_comb begin
        prefix[0]=0;
        for(int k=1;k<=SIZE;k++) prefix[k]=LIMIT'(request[k-1]);
        for(int step=1;step<SIZE;step*=2)
            for(int k=SIZE;k>step;k--) prefix[k]=merge_counts(prefix[k],prefix[k-step]);
    end
endmodule

module x1_oldest #(parameter int SIZE=48, LIMIT=3)(
    input logic [SIZE-1:0] request,
    output logic [SIZE-1:0] grant
);
    logic [LIMIT-1:0] prefix[SIZE+1];
    x1_rank #(.SIZE(SIZE),.LIMIT(LIMIT)) ranks(.request,.prefix);
    for(genvar k=0;k<SIZE;k++) begin : ports
        assign grant[k]=request[k] && !prefix[k][LIMIT-1];
    end
endmodule
