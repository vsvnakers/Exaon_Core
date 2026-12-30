// One prediction per decoded block. Snapshot speculative history and RAS
// pointer at each branch. Only retired branches train the tables.
module x1_predict import x1_pkg::*; #(
    parameter bit ADVANCED=1, PREDICT=1
)(
    input logic clk,rst,accept,redirect,
    input decode_t request,
    input prediction_t restore,
    output prediction_t prediction,
    input logic train,actual,
    input decode_t retired,
    input prediction_t original,
    input word_t resolved
);
    logic [31:0] history;
    word_t ras[32];
    logic [5:0] top;
    logic [1:0] base[4096];
    logic [4095:0] base_valid;
    logic [7:0] itag[512],btag[128];
    word_t indirect[512],btb[128];
    logic [511:0] iv;
    logic [127:0] bv;
    wire [11:0] r=request.pc[12:1]^request.pc[24:13];
    wire [11:0] w=retired.pc[12:1]^retired.pc[24:13];
    wire [8:0] ir=r[8:0]^history[8:0];
    wire [8:0] iw=w[8:0]^original.history[8:0];
    wire [7:0] ik=request.pc[20:13]^history[16:9];
    wire [7:0] wk=retired.pc[20:13]^original.history[16:9];
    wire [31:0] ins=request.ins;
    wire cond=ins[6:0]==7'h63;
    wire jal=ins[6:0]==7'h6f;
    wire jalr=ins[6:0]==7'h67;
    wire push=(jal || jalr) && (ins[11:7]==1 || ins[11:7]==5);
    wire pop=jalr && (ins[19:15]==1 || ins[19:15]==5) && ins[19:15]!=ins[11:7];
    wire [63:0] direct=request.pc+(jal ?
        {{43{ins[31]}},ins[31],ins[19:12],ins[20],ins[30:21],1'b0} :
        {{51{ins[31]}},ins[31],ins[7],ins[30:25],ins[11:8],1'b0});
    function automatic logic [1:0] sat(input logic [1:0] x,input logic up);
        return up ? (&x ? x : x+1'b1) : (|x ? x-1'b1 : x);
    endfunction
    logic [2:0] hit,direction,strong_vote;
    wire update=train && retired.ins[6:0]==7'h63;
    wire wrong=original.taken!=actual;
    // Tagged histories of lengths 4, 12 and 32. A weak provider may
    // defer to the independent signed-bias corrector.
    for(genvar g=0;g<3;g++) begin : tagged_history
        localparam logic [31:0] MASK=g==0 ? 32'hf : g==1 ? 32'hfff : 32'hffffffff;
        logic [511:0] live;
        logic [7:0] tags[512];
        logic [2:0] count[512];
        wire [31:0] h=history&MASK, t=original.history&MASK;
        wire [8:0] a=r[8:0]^h[8:0]^h[17:9]^h[26:18]^{4'b0,h[31:27]};
        wire [8:0] b=w[8:0]^t[8:0]^t[17:9]^t[26:18]^{4'b0,t[31:27]};
        wire [7:0] key=request.pc[16:9]^h[7:0]^h[15:8]^h[23:16]^h[31:24];
        wire [7:0] key_w=retired.pc[16:9]^t[7:0]^t[15:8]^t[23:16]^t[31:24];
        assign hit[g]=live[a] && tags[a]==key;
        assign direction[g]=count[a][2];
        assign strong_vote[g]=count[a]!=3 && count[a]!=4;
        always_ff @(posedge clk) begin
            if(rst) live<=0;
            else if(update && ADVANCED) begin
                if(live[b] && tags[b]==key_w) begin
                    if(actual && !(&count[b])) count[b]<=count[b]+1'b1;
                    if(!actual && |count[b]) count[b]<=count[b]-1'b1;
                end else if(wrong && original.history[1:0]%3==g) begin
                    live[b]<=1;
                    tags[b]<=key_w;
                    count[b]<=actual ? 4 : 3;
                end
            end
        end
    end
    logic [1:0] bias[1024];
    logic [1023:0] bias_valid;
    wire [9:0] br=r[9:0]^history[9:0]^history[19:10];
    wire [9:0] bw=w[9:0]^original.history[9:0]^original.history[19:10];
    logic [7:0] loop_tag[128];
    logic [127:0] loop_live;
    // Training follows retirement. On short loops the iteration count
    // can lag fetch by an entire trip through the loop.
    localparam int SHORT_LOOP=32;
    logic [11:0] trips[128],iteration[128];
    logic [1:0] confidence[128];
    wire [6:0] lr=r[6:0],lw=w[6:0];
    logic vote;
    always_comb begin
        vote=base_valid[r] ? base[r][1] : ins[31];
        if(ADVANCED) begin
            for(int k=0;k<3;k++) if(hit[k]) begin
                vote=direction[k];
                if(!strong_vote[k] && bias_valid[br] && bias[br][1]==bias[br][0])
                    vote=bias[br][1];
            end
            if(ins[31] && trips[lr]>12'(SHORT_LOOP) && loop_live[lr] && loop_tag[lr]==request.pc[15:8] && &confidence[lr])
                vote=iteration[lr]!=trips[lr];
        end
        prediction.history=history;
        prediction.ras=top;
        if(push && (!pop || top==0)) prediction.ras=top+1'b1;
        if(!push && pop && top!=0) prediction.ras=top-1'b1;
        prediction.taken=PREDICT && (jal || (cond && vote));
        prediction.target=direct;
        if(jalr && PREDICT) begin
            prediction.target=btb[lr];
            prediction.taken=bv[lr] && btag[lr]==request.pc[15:8];
            if(ADVANCED && iv[ir] && itag[ir]==ik) begin
                prediction.taken=1;
                prediction.target=indirect[ir];
            end
            if(pop && top!=0) begin
                prediction.taken=1;
                prediction.target=ras[top[4:0]-1'b1];
            end
        end
        if(!prediction.taken) prediction.target=nextpc(request);
    end
    always_ff @(posedge clk) begin
        if(rst) begin
            history<=0; top<=0; base_valid<=0; bv<=0; iv<=0; bias_valid<=0; loop_live<=0;
        end else begin
            if(redirect) begin
                history<=restore.history;
                top<=restore.ras;
            end else if(accept) begin
                if(cond) history<={history[30:0],prediction.taken};
                if(push) begin
                    ras[top[4:0]-{4'b0,pop && top!=0}]<=nextpc(request);
                    if(!pop || top==0) top<=top+1'b1;
                end else if(pop && top!=0) top<=top-1'b1;
            end
            if(update) begin
                base_valid[w]<=1;
                base[w]<=base_valid[w] ? sat(base[w],actual) : actual ? 2 : 1;
                bias_valid[bw]<=1;
                bias[bw]<=bias_valid[bw] ? sat(bias[bw],actual) : actual ? 2 : 1;
                if(retired.ins[31]) begin
                    loop_live[lw]<=1; loop_tag[lw]<=retired.pc[15:8];
                    if(!loop_live[lw] || loop_tag[lw]!=retired.pc[15:8]) begin
                        iteration[lw]<={11'b0,actual}; trips[lw]<=0; confidence[lw]<=0;
                    end else if(actual) iteration[lw]<=iteration[lw]+1'b1;
                    else begin
                        confidence[lw]<=trips[lw]==iteration[lw] ? sat(confidence[lw],1) : 0;
                        trips[lw]<=iteration[lw]; iteration[lw]<=0;
                    end
                end
            end
            if(train && retired.ins[6:0]==7'h67) begin
                bv[lw]<=1; btag[lw]<=retired.pc[15:8]; btb[lw]<=resolved;
                iv[iw]<=1; itag[iw]<=wk; indirect[iw]<=resolved;
            end
        end
    end
endmodule
