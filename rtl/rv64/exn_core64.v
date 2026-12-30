// IF -> PD -> ID -> EX -> MEM -> MR -> WB -> COMMIT. The fetch window
// starts at pc. A redirect cancels any outstanding speculative fetch.
module exn_core64 #(
    parameter [63:0] RESET_PC=64'h80000000,
    parameter PRIV=0
)(
    input clk,rst,
    output fetch_valid,
    output reg [63:0] pc,
    input fetch_ready,fetch_fault,fetch_access,fetch_split,
    input [63:0] fetch_data,
    input pair_ok,
    output data_valid,
    output [63:0] data_addr,data_wdata,
    output [7:0] data_wstrb,
    output [1:0] data_size,
    input data_ready,data_fault,data_access,
    input [63:0] data_rdata,
    output [5:0] atomic_op,
    output reg halted,
    output reg [3:0] cause,
    output [63:0] debug_a0,
    input [63:0] timer,
    input mtip,msip,meip,seip,
    output [63:0] satp,status,
    output [1:0] priv,
    output flush,translation_flush,invalidate,
    output retire,dual,user_retire
);
    wire [31:0] c0,c1;
    wire bad0,bad1;
    wire short0=fetch_data[1:0]!=3;
    wire [31:0] tail=short0 ? fetch_data[47:16] : fetch_data[63:32];
    wire short1=tail[1:0]!=3;
    exn_rvc_dec #(.XLEN(64)) expand0(fetch_data[15:0],c0,bad0);
    exn_rvc_dec #(.XLEN(64)) expand1(tail[15:0],c1,bad1);
    wire [31:0] i0=short0 ? c0 : fetch_data[31:0];
    wire [31:0] i1=short1 ? c1 : tail;
    function simple;
    /* verilator lint_off UNUSEDSIGNAL */
        input [31:0] inst;
    /* verilator lint_on UNUSEDSIGNAL */
        begin
            case(inst[6:0])
                7'h13,7'h1b,7'h17,7'h37: simple=1;
                7'h33,7'h3b: simple=inst[31:25]!=1;
                default: simple=0;
            endcase
        end
    endfunction
    // Reject RAW and WAW even for immediate fields that resemble registers.
    wire pair=pair_ok && !fetch_fault && !(short0 && bad0) && !(short1 && bad1) &&
        simple(i0) && (simple(i1) || i1[6:0]==7'h63) &&
        (i0[11:7]==0 || (i0[11:7]!=i1[19:15] && i0[11:7]!=i1[24:20] && i0[11:7]!=i1[11:7]));
    wire [63:0] next_fetch=pc+(short0 ? 64'd2 : 64'd4)+(pair ? (short1 ? 64'd2 : 64'd4) : 0);
    reg pdv,idv,xv,mv;
    // Bundle carries both instruction PCs implicitly through the first length.
    reg [133:0] pd,id,ex;
    wire access,split,pf,bad,two,small0;
    wire [63:0] xpc;
    wire [31:0] inst,second;
    assign {access,split,pf,bad,two,small0,xpc,inst,second}=ex;
    wire [63:0] pc1=xpc+(small0 ? 64'd2 : 64'd4);
    wire [6:0] op=inst[6:0];
    wire [2:0] f=inst[14:12];
    // Result bundles carry the two destinations through the final stages.
    reg [139:0] mr,wb,commit;
    reg [2:0] valid,paired;
    // Carry the privilege at issue through MEM, MR, WB and COMMIT.
    // SRET itself must not count as a user instruction.
    reg [3:0] user_pipe;
    assign user_retire=retire && user_pipe[3];
    assign retire=valid[2];
    assign dual=paired[2] && retire;
    wire [63:0] ra,rb,rc,rd;
    exn_regfile #(.XLEN(64)) regs(
        .clk(clk),.wen(retire && commit[139]),.waddr(commit[138:134]),.wdata(commit[133:70]),
        .wen2(dual && commit[69]),.waddr2(commit[68:64]),.wdata2(commit[63:0]),
        .raddr1(inst[19:15]),.raddr2(inst[24:20]),.raddr3(second[19:15]),.raddr4(second[24:20]),
        .rdata1(ra),.rdata2(rb),.rdata3(rc),.rdata4(rd),.debug_a0(debug_a0));
    reg [63:0] mpc,maddr,mvalue,msecond,msrc;
    /* verilator lint_off UNUSEDSIGNAL */
    reg [31:0] mi;
    /* verilator lint_on UNUSEDSIGNAL */
    reg mw,mw2,mpair,mload,mstore,mamo;
    reg [4:0] md2;
    wire [2:0] mf=mi[14:12];
    assign data_valid=mv && (mload || mstore || mamo) && !rst;
    assign data_addr=maddr;
    assign data_size=mf[1:0];
    assign atomic_op={mamo,mi[31:27]};
    wire [7:0] lanes=8'hff >> (8-(1<<data_size));
    assign data_wstrb=data_valid && mstore ? lanes << maddr[2:0] : 0;
    assign data_wdata=msrc << {maddr[2:0],3'b0};
    wire [63:0] bytes_in=data_rdata >> {maddr[2:0],3'b0};
    reg [63:0] loaded;
    always @* case(data_size)
        0: loaded={{56{!mf[2] && bytes_in[7]}},bytes_in[7:0]};
        1: loaded={{48{!mf[2] && bytes_in[15]}},bytes_in[15:0]};
        2: loaded={{32{!mf[2] && bytes_in[31]}},bytes_in[31:0]};
        default: loaded=bytes_in;
    endcase
    wire [139:0] mem={mw,mi[11:7],(mload || mamo) ? loaded : mvalue,mw2,md2,msecond};
    function [63:0] forward;
        input [4:0] r;
        input [63:0] original;
        begin
            forward=original;
            if (r!=0) begin
                if(valid[1] && wb[139] && wb[138:134]==r) forward=wb[133:70];
                if(valid[1] && wb[69] && wb[68:64]==r) forward=wb[63:0];
                if(valid[0] && mr[139] && mr[138:134]==r) forward=mr[133:70];
                if(valid[0] && mr[69] && mr[68:64]==r) forward=mr[63:0];
                if(mv && mem[139] && mem[138:134]==r) forward=mem[133:70];
                if(mv && mem[69] && mem[68:64]==r) forward=mem[63:0];
            end
        end
    endfunction
    wire [63:0] a=forward(inst[19:15],ra),b=forward(inst[24:20],rb);
    wire [63:0] c=forward(second[19:15],rc),d=forward(second[24:20],rd);
    wire legal,jump,writes,load,store,divide,taken,legal2,taken2,writes2;
    wire [63:0] alu,alu2,div_a,div_b,quotient;
    exn_lane64 lane0(inst,xpc,a,b,legal,jump,writes,load,store,divide,taken,alu,div_a,div_b);
    /* verilator lint_off PINCONNECTEMPTY */
    exn_lane64 #(.WITH_M(0)) lane1(.insn(second),.pc(pc1),.a(c),.b(d),.legal(legal2),.jump(),.writes(writes2),.load(),.store(),.divide(),.branch_taken(taken2),.alu(alu2),.div_a(),.div_b());
    /* verilator lint_on PINCONNECTEMPTY */
    wire amo=op==7'h2f && (f==2 || f==3) &&
        (inst[31:27]==0 || inst[31:27]==1 || (inst[31:27]==2 && inst[24:20]==0) ||
         inst[31:27]==3 || inst[31:27]==4 || inst[31:27]==8 || inst[31:27]==12 ||
         inst[31:27]==16 || inst[31:27]==20 || inst[31:27]==24 || inst[31:27]==28);
    wire [63:0] addr=amo ? a : alu;
    wire misaligned=(load || store || amo) && |(addr[2:0] & ((3'd1<<f[1:0])-1'b1));
    wire memory_wait=data_valid && !data_ready;
    wire mfault=data_valid && data_ready && data_fault;
    reg dividing;
    wire div_done;
    wire start=xv && !memory_wait && !mfault && !halted && !rst;
    wire issue=start && (!divide || div_done);
    wire [63:0] target,csr_value;
    wire trap,sys_redirect;
    wire [3:0] trap_cause;
    wire [63:0] trap_pc=mfault ? mpc : xpc;
    wire write_fault=mstore || (mamo && mi[31:27]!=2);
    wire [3:0] fault_code=mfault ? (data_access ? (write_fault ? 7 : 5) : (write_fault ? 15 : 13)) :
        pf ? (access ? 1 : 12) : bad || (!legal && !amo && op!=7'h73) ? 2 :
        misaligned ? (store || (amo && inst[31:27]!=2) ? 6 : 4) : 0;
    exn_priv64 #(.ENABLED(PRIV)) priv_unit(
        .clk(clk),.rst(rst),.fire(issue || mfault),.pc(trap_pc),.inst(inst),.a(a),
        .fault(fault_code),.fault_addr(mfault ? maddr : pf ? xpc+(split ? 64'd2 : 0) : addr),
        .timer(timer),.mtip(mtip),.msip(msip),.meip(meip),.seip(seip),
        .retire(retire),.dual(dual),.priv(priv),.satp(satp),.status(status),
        .trap(trap),.trap_cause(trap_cause),.target(target),.redirect(sys_redirect),.value(csr_value));
    wire replay_tail=two && !legal2;
    wire fence=op==7'h0f;
    assign translation_flush=issue && op==7'h73 &&
        ((f==0 && inst[31:25]==9) || (f!=0 && inst[31:20]==12'h180));
    assign invalidate=issue && fence && f==1;
    assign flush=mfault || (issue && (trap || sys_redirect || jump || taken ||
                 (two && taken2) || replay_tail || fence || op==7'h73));
    wire [63:0] redirect_pc=trap || sys_redirect ? target :
        jump || taken ? {alu[63:1],1'b0} : two && taken2 && legal2 ? alu2 : pc1;
    exn_div #(.XLEN(64)) divider(clk,rst,flush,start && divide && !dividing,
                                div_a,div_b,f[1:0],div_done,quotient);
    wire advance=!memory_wait && (!xv || !divide || div_done);
    assign fetch_valid=advance && !halted && !rst && !flush;
    always @(posedge clk) begin
        if(rst) begin
            pc<=RESET_PC;
            halted<=0; cause<=0; dividing<=0;
            pdv<=0; idv<=0; xv<=0; mv<=0;
            valid<=0; paired<=0; user_pipe<=0;
        end else begin
            // Older results always drain, including during a divide or trap.
            user_pipe[3:1]<=user_pipe[2:0];
            if(issue) user_pipe[0]<=priv==0;
            valid<={valid[1:0],mv && !memory_wait && !mfault};
            paired<={paired[1:0],mpair};
            commit<=wb; wb<=mr; mr<=mem;
            if(!memory_wait) mv<=issue && !trap;
            if(start && divide) dividing<=!div_done;
            if(issue) begin
                mpc<=xpc; mi<=inst; maddr<=addr; msrc<=b;
                mload<=load; mstore<=store; mamo<=amo;
                mw<=writes || amo || (op==7'h73 && f!=0);
                mvalue<=jump ? pc1 : op==7'h73 ? csr_value :
                    divide ? (op==7'h3b ? {{32{quotient[31]}},quotient[31:0]} : quotient) : alu;
                mpair<=two && legal2;
                mw2<=two && legal2 && writes2;
                md2<=second[11:7]; msecond<=alu2;
            end
            if(flush) begin
                pdv<=0; idv<=0; xv<=0; dividing<=0;
                pc<=redirect_pc;
                if(trap && !PRIV) begin
                    pc<=trap_pc; cause<=trap_cause; halted<=1;
                end
            end else if(advance) begin
                xv<=idv; ex<=id;
                idv<=pdv; id<=pd;
                pdv<=fetch_valid && fetch_ready;
                if(fetch_valid && fetch_ready) begin
                    pd<={fetch_access,fetch_split,fetch_fault,short0 && bad0,pair,short0,pc,i0,i1};
                    pc<=next_fetch;
                end
            end
        end
    end
endmodule
