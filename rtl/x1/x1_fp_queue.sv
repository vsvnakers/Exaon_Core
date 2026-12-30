// The first N ROB entries form an independent FP issue window. A physical
// destination is the ROB slot itself, including for f0. Search only older,
// live entries so branch rollback cannot leave a stale mapping.
module x1_fp_queue import x1_pkg::*; #(
    parameter int N=8,B=8
)(
    input logic clk,rst,flush,enable,
    input logic [2:0] frm,
    input logic [B-1:0] head,
    input logic [B:0] used,
    input ins_t ins[N],
    input logic [N-1:0] done,waiting,fault,
    input word_t results[N],regs[32],
    input logic accept,returning,
    input logic [7:0] dest,
    input word_t value,
    output fp_request_t request,
    output logic issue,illegal,
    output logic [B-1:0] slot,
    output logic [N-1:0] store_ready,
    output word_t store_data[N]
);
    localparam int K=$clog2(N);
    initial if(B>8 || N<2 || N>(1<<B)) $fatal(1,"invalid FP tag or window size");
    typedef struct packed {logic mapped; logic [K-1:0] tag;} mapping_t;
    // Only an older writer in the window can override the committed value.
    // Compare in parallel and give priority to the youngest matching writer.
    function automatic mapping_t resolve(input logic [4:0] source,input int limit);
        mapping_t m;
        m='0;
        for(int j=0;j<N;j++) if(j<limit && source==ins[j][11:7] &&
            (fp_math(ins[j]) || (fp_memory(ins[j]) && !ins[j][5]))) m={1'b1,K'(j)};
        return m;
    endfunction
    mapping_t sources[N][3];
    logic [N-1:0] eligible;
    // A branch resolves before a younger FP op can enter the shared FPU.
    // Older operations may finish across a recovery. Traps flush all tags.
    always_comb begin
        logic branch;
        branch=0;
        for(int k=0;k<N;k++) begin
            sources[k][0]=resolve(ins[k][19:15],k);
            sources[k][1]=resolve(ins[k][24:20],k);
            sources[k][2]=resolve(ins[k][31:27],k);
            eligible[k]=k<used && !branch && !waiting[k] && !done[k] && fp_math(ins[k]);
            if(control(ins[k]) && !done[k]) branch=1;
        end
    end

    logic [N-1:0] ready,bypass;
    word_t published[N];
    for(genvar k=0;k<N;k++) begin
        assign bypass[k]=returning && B'(dest)==head+B'(k);
        assign ready[k]=(done[k] && !fault[k]) || bypass[k];
        assign published[k]=bypass[k] ? value : results[k];
    end
    function automatic logic available(input mapping_t s);
        return !s.mapped || ready[s.tag];
    endfunction
    function automatic word_t read_source(input mapping_t s,input logic [4:0] r);
        return s.mapped ? published[s.tag] : regs[r];
    endfunction
    always_comb begin
        logic found;
        logic [K-1:0] selected;
        ins_t op;
        logic [2:0] rm;
        found=0; selected=0;
        for(int k=0;k<N;k++) begin
            store_ready[k]=available(sources[k][1]);
            store_data[k]=read_source(sources[k][1],ins[k][24:20]);
            if(!found && eligible[k] && available(sources[k][0]) && available(sources[k][1]) &&
               (ins[k][6:0]==7'h53 || available(sources[k][2]))) begin
                selected=K'(k);
                found=1;
            end
        end
        op=ins[selected];
        rm=op[14:12]==7 ? frm : op[14:12];
        slot=head+B'(selected);
        illegal=found && (!enable || op[26] || rm>4);
        request.valid=found && !illegal && !rst && !flush;
        request.tag=8'(slot);
        request.ins=op;
        request.a=read_source(sources[selected][0],op[19:15]);
        request.b=read_source(sources[selected][1],op[24:20]);
        request.c=read_source(sources[selected][2],op[31:27]);
    end
    assign issue=illegal || (request.valid && accept);
`ifdef X1_ASSERT
    // Independent architectural-name model checks RAW/WAW and f0 at every
    // window position, even if a branch or backpressure prevents issue.
    always_ff @(posedge clk) if(!rst && !flush) begin : check_rename
        mapping_t names[32];
        for(int r=0;r<32;r++) names[r]='0;
        for(int k=0;k<N;k++) if(k<used) begin
            assert(sources[k][0]==names[ins[k][19:15]]);
            assert(sources[k][1]==names[ins[k][24:20]]);
            assert(sources[k][2]==names[ins[k][31:27]]);
            if(fp_math(ins[k]) || (fp_memory(ins[k]) && !ins[k][5]))
                names[ins[k][11:7]]={1'b1,K'(k)};
        end
    end
    always_ff @(posedge clk) if(!rst && !flush && returning) begin
        assert(B'(dest)-head<used && int'(B'(B'(dest)-head))<N);
        assert(waiting[K'(B'(dest)-head)]);
    end
`endif
endmodule
