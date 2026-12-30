// Variable-length RV64 fetch. The FTQ buffers complete decoded blocks.
// A 32-bit instruction starting in the last halfword needs two lines.
module x1_front import x1_pkg::*; #(
    parameter int W=4, DEPTH=64,
    parameter word_t RESET_PC=64'h80000000,
    parameter bit FAST=1, ADVANCED=1, PREDICT=1
)(
    input logic clk,rst,redirect,
    input prediction_t restore,
    output word_t fetch_pc,fetch_next,
    output logic request,
    input logic hit,error,
    input logic [3:0] fetch_fault,
    input logic [511:0] line,
    output decode_t bundle[W],
    output prediction_t prediction,
    output logic [3:0] count,
    input logic consume,
    input logic train,actual,
    input decode_t retired,
    input prediction_t original,
    input word_t resolved
);
    localparam int Q=$clog2(DEPTH);
    logic [Q:0] head,tail;
    word_t pc;
    logic split;
    logic [15:0] first_half;
    wire [5:0] offset=pc[5:0];
    assign fetch_pc=split ? pc+2 : pc;
    assign request=tail-head!=(Q+1)'(DEPTH) && !rst;
    wire boundary=!split && offset==62 && line[497:496]==3;
    wire fire=request && (error || (hit && !boundary));
    wire [527:0] window=split ? {line,first_half} : {16'b0,line} >> {offset,3'b0};
    wire [6:0] available=split ? 66 : 64-{1'b0,offset};
    wire [6:0] pos[W+1];
    wire stop[W+1];
    assign pos[0]=0;
    assign stop[0]=0;
    decode_t data[W];
    for(genvar j=0;j<W;j++) begin : decode
        wire [31:0] raw=window[{pos[j],3'b0}+:32];
        wire [31:0] expanded;
        wire bad; wire short_ins=raw[1:0]!=3;
`ifdef EXN_RV64_FD
        exn_rvcd64 expand(raw[15:0],expanded,bad);
`else
        exn_rvc_dec #(.XLEN(64)) expand(raw[15:0],expanded,bad);
`endif
        wire [6:0] endpos=pos[j]+(short_ins ? 2 : 4);
        wire full=endpos<=available;
        wire [31:0] i=short_ins ? expanded : raw;
        wire keep=!stop[j] && (full || (j==0 && error));
        assign data[j].ins=error ? 0 : i;
        assign data[j].pc=pc+word_t'(pos[j]);
        assign data[j].compressed=error ? split : short_ins;
        assign data[j].fault=error ? fetch_fault : (bad && short_ins) ? 2 : 0;
        assign pos[j+1]=keep ? endpos : pos[j];
        assign stop[j+1]=!keep || control(i) || serial(i) || error || (bad && short_ins);
    end
    logic [3:0] n;
    decode_t last;
    always_comb begin
        n=0; last=data[0];
        for(int j=0;j<W;j++) if(pos[j+1]!=pos[j]) begin
            n=4'(j+1); last=data[j];
        end
    end
    prediction_t predicted;
    x1_predict #(.ADVANCED(ADVANCED),.PREDICT(PREDICT)) predictor(
        .clk,.rst,.accept(fire),.redirect,.request(last),.restore,.prediction(predicted),
        .train,.actual,.retired,.original,.resolved);
    // Present the next set before the SRAM edge, including split RVC fetches.
    assign fetch_next=rst ? RESET_PC : redirect ? restore.target :
        fire ? predicted.target : request && hit && boundary ? pc+2 : fetch_pc;
    prediction_t targets[DEPTH];
    logic [3:0] sizes[DEPTH];
    wire direct=FAST && head==tail && fire;
    assign prediction=direct ? predicted : targets[head[Q-1:0]];
    assign count=direct ? n : head==tail ? 0 : sizes[head[Q-1:0]];
    for(genvar j=0;j<W;j++) begin : slots
        decode_t storage[DEPTH];
        assign bundle[j]=direct ? data[j] : storage[head[Q-1:0]];
        always_ff @(posedge clk) if(fire) storage[tail[Q-1:0]]<=data[j];
    end
    always_ff @(posedge clk) begin
        if(rst || redirect) begin
            head<=0; tail<=0; split<=0; pc<=rst ? RESET_PC : restore.target;
        end else begin
            if(consume) head<=head+1'b1;
            if(request && hit && boundary) begin
                first_half<=line[511:496]; split<=1;
            end
            if(fire) begin
                tail<=tail+1'b1;
                pc<=predicted.target;
                split<=0;
                targets[tail[Q-1:0]]<=predicted;
                sizes[tail[Q-1:0]]<=n;
            end
        end
    end
endmodule
