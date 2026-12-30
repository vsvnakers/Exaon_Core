// Fetch-group BTB and a small TAGE direction predictor. The base table
// is bimodal. Tagged banks use 4 and 16 outcomes, longest match first.
// A retirement update rechecks tags in case an older branch evicted an
// entry after prediction. Targets are local hints, always verified in EX.
module exn_btb64(
    input clk,rst,clear,
    input [15:1] index_pc,
    input [15:0] history,
    input [20:1] ras_top,
    input ras_valid,
    output taken,
    output [20:1] target,
    output [1:0] provider,
    output alternate,
    input train,control,conditional,is_return,direction,local_target,
    input [15:1] source,
    input [20:1] destination,
    input [15:0] snapshot,
    input [1:0] used,
    input predicted,other
);
    function [6:0] index;
        input [15:1] idx_pc;
        begin index=idx_pc[7:1]^idx_pc[14:8]^{6'b0,idx_pc[15]}; end
    endfunction
    function [2:0] update;
        input [2:0] old;
        input actual;
        begin update=actual ? (&old ? old : old+1'b1) : (|old ? old-1'b1 : old); end
    endfunction
    reg [127:0] valid;
    reg [7:0] tag[0:127];
    reg [19:0] targets[0:127];
    reg [127:0] cond,returns;
    reg [1:0] base[0:127];
    wire [6:0] r=index(index_pc),w=index(source);
    wire match=valid[r] && tag[r]==index_pc[15:8];
    wire same=valid[w] && tag[w]==source[15:8];
    wire [1:0] old=base[w];
    wire [1:0] hit,positive;
    assign provider=hit[1] ? 2 : hit[0] ? 1 : 0;
    assign alternate=(&hit) ? positive[0] : base[r][1];
    assign taken=match && (!cond[r] || (hit[1] ? positive[1] : hit[0] ? positive[0] : base[r][1]));
    assign target=returns[r] && ras_valid ? ras_top : targets[r];
    always @(posedge clk) begin
        if(rst || clear) valid<=0;
        else if(train) begin
            if(control && local_target) begin
                valid[w]<=1; tag[w]<=source[15:8]; targets[w]<=destination;
                cond[w]<=conditional; returns[w]<=is_return;
                if(!same) base[w]<=direction ? 2 : 1;
                else if(conditional) base[w]<=direction ? (&old ? old : old+1'b1) : (|old ? old-1'b1 : old);
            end else if(same) valid[w]<=0;
        end
    end

    wire [1:0] available;
    wire miss=predicted!=direction;
    genvar i;
    generate for(i=0;i<2;i=i+1) begin : tage
        reg [31:0] live,useful;
        reg [7:0] tags[0:31];
        reg [2:0] counter[0:31];
        wire [15:0] h=i==0 ? {12'b0,history[3:0]} : history;
        wire [15:0] t=i==0 ? {12'b0,snapshot[3:0]} : snapshot;
        wire [4:0] rd=r[4:0]^h[4:0]^h[9:5]^h[14:10]^{4'b0,h[15]};
        wire [4:0] wr=w[4:0]^t[4:0]^t[9:5]^t[14:10]^{4'b0,t[15]};
        wire [7:0] key=index_pc[15:8]^{index_pc[7:6],6'b0}^h[7:0]^h[15:8];
        wire [7:0] trained=source[15:8]^{source[7:6],6'b0}^t[7:0]^t[15:8];
        assign hit[i]=live[rd] && tags[rd]==key;
        assign positive[i]=counter[rd][2];
        assign available[i]=!live[wr] || !useful[wr];
        wire choose;
        if(i==0) begin : shorter assign choose=used==0; end
        else begin : longer assign choose=used==1 || (used==0 && !available[0]); end
        always @(posedge clk) begin
            if(rst || clear) begin live<=0; useful<=0; end
            else if(train && conditional && local_target) begin
                if(used==i+1 && live[wr] && tags[wr]==trained) begin
                    counter[wr]<=update(counter[wr],direction);
                    if(predicted!=other) useful[wr]<=!miss;
                end else if(miss && choose) begin
                    // Age a blocking entry, or allocate one longer history.
                    useful[wr]<=0;
                    if(available[i]) begin
                        live[wr]<=1; tags[wr]<=trained;
                        counter[wr]<=direction ? 4 : 3;
                    end
                end
            end
        end
    end endgenerate
endmodule
