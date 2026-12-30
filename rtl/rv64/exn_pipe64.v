// IF -> PD -> ID -> EX -> MEM -> MR -> WB -> COMMIT. The fetch window
// starts at pc. A redirect cancels any outstanding speculative fetch.
module exn_pipe64 #(
    parameter [63:0] RESET_PC=64'h80000000,
    parameter PRIV=0, PREDICT=1, LOAD_BYPASS=0
)(
    input clk,rst,
    output fetch_valid,fetch_redirect,fetch_hint,
    output [20:3] fetch_target,
    output [3:0] fetch_step,
    output reg [63:0] pc,
    input fetch_ready,fetch_fault,fetch_access,fetch_split,
    input [63:0] fetch_data,
    input pair_ok,
    output data_valid,load_hint,
    output [63:0] load_guess,
    output [63:0] data_addr,data_wdata,
    output [7:0] data_wstrb,
    output [1:0] data_size,
    input data_ready,data_fault,data_access,
    input [63:0] data_rdata,fast_data,
    input fast_load,store_push,store_done,store_error,
    output [63:0] store_pc,
    input [63:0] sb_pc,sb_addr,
    output sb_accept,sb_commit,
    output [5:0] atomic_op,
    output reg halted,
    output reg [3:0] cause,
    output [63:0] debug_a0,
    input [63:0] timer,
    input mtip,msip,meip,seip,
    input [63:12] page,
    input machine,execute,protect_write,
    output allow,locked,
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
`ifdef EXN_RV64_FD
    exn_rvcd64 expand0(fetch_data[15:0],c0,bad0);
    exn_rvcd64 expand1(tail[15:0],c1,bad1);
`else
    exn_rvc_dec #(.XLEN(64)) expand0(fetch_data[15:0],c0,bad0);
    exn_rvc_dec #(.XLEN(64)) expand1(tail[15:0],c1,bad1);
`endif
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
    // Only compare real sources and destinations, not immediate fields.
    wire use1=i1[6:0]!=7'h37 && i1[6:0]!=7'h17;
    wire use2=i1[6:0]==7'h33 || i1[6:0]==7'h3b || i1[6:0]==7'h63;
    wire pair=pair_ok && !fetch_fault && !(short0 && bad0) && !(short1 && bad1) &&
        (simple(i0) || i0[6:0]==7'h03 || i0[6:0]==7'h23) && (simple(i1) || i1[6:0]==7'h63) &&
        (i0[6:0]==7'h23 || i0[11:7]==0 || ((!use1 || i0[11:7]!=i1[19:15]) && (!use2 || i0[11:7]!=i1[24:20]) &&
                         (i1[6:0]==7'h63 || i0[11:7]!=i1[11:7])));
    assign fetch_step=(short0 ? 4'd2 : 4'd4)+(pair ? (short1 ? 4'd2 : 4'd4) : 4'd0);
    wire [63:0] next_fetch=pc+{60'b0,fetch_step};
    wire predict;
    wire [20:1] predicted_low;
    assign fetch_hint=PREDICT && predict;
    assign fetch_target=predicted_low[20:3];
    wire [20:0] ex_hint;
    reg pdv,idv,xv,mv;
    // Bundle carries both instruction PCs implicitly through the first length.
    reg [134:0] pd,id,ex;
    wire second_short,access,split,pf,bad,two,small0;
    wire [63:0] xpc;
    wire [31:0] inst,second;
    assign {second_short,access,split,pf,bad,two,small0,xpc,inst,second}=ex;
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
    // Register the four ID reads before EX. While EX is held, snoop
    // draining commits so a dependent instruction never sees stale data.
    wire [63:0] ra,rb,rc,rd;
    reg [63:0] xa,xb,xc,xd;
    exn_regfile #(.XLEN(64)) regs(
        .clk(clk),.wen(retire && commit[139]),.waddr(commit[138:134]),.wdata(commit[133:70]),
        .wen2(dual && commit[69]),.waddr2(commit[68:64]),.wdata2(commit[63:0]),
        .raddr1(id[51:47]),.raddr2(id[56:52]),.raddr3(id[19:15]),.raddr4(id[24:20]),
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
    function [63:0] extend_load;
        input [63:0] raw;
        input [2:0] offset,kind;
        reg [63:0] bytes_in;
        begin
            bytes_in=raw >> {offset,3'b0};
            case(kind[1:0])
                0: extend_load={{56{!kind[2] && bytes_in[7]}},bytes_in[7:0]};
                1: extend_load={{48{!kind[2] && bytes_in[15]}},bytes_in[15:0]};
                2: extend_load={{32{!kind[2] && bytes_in[31]}},bytes_in[31:0]};
                default: extend_load=bytes_in;
            endcase
        end
    endfunction
    // Default: keep synchronous SRAM off the same-cycle EX ALU path.
    // Dependent consumers forward the aligned hit from MR one cycle later.
    wire [63:0] loaded=extend_load(data_rdata,maddr[2:0],mf);
    wire [63:0] result=(mload || mamo) ? loaded : mvalue;
    wire [63:0] hit_result=extend_load(fast_data,maddr[2:0],mf);
    wire [139:0] mem={mw,mi[11:7],fast_load ? hit_result : result,mw2,md2,msecond};
    function [63:0] snoop;
        input [4:0] r;
        input [63:0] original;
        begin
            snoop=original;
            if(r!=0 && retire && commit[139] && commit[138:134]==r) snoop=commit[133:70];
            if(r!=0 && dual && commit[69] && commit[68:64]==r) snoop=commit[63:0];
        end
    endfunction
    function [63:0] forward;
        input [4:0] r;
        input [63:0] original;
        begin
            forward=snoop(r,original);
            if (r!=0) begin
                if(valid[1] && wb[139] && wb[138:134]==r) forward=wb[133:70];
                if(valid[1] && wb[69] && wb[68:64]==r) forward=wb[63:0];
                if(valid[0] && mr[139] && mr[138:134]==r) forward=mr[133:70];
                if(valid[0] && mr[69] && mr[68:64]==r) forward=mr[63:0];
                if(mv && mem[139] && mem[138:134]==r) forward=LOAD_BYPASS ? mem[133:70] : result;
                if(mv && mem[69] && mem[68:64]==r) forward=mem[63:0];
            end
        end
    endfunction
    wire [63:0] a=forward(inst[19:15],xa),b=forward(inst[24:20],xb);
    // Probe with the forwarded base. MEM rechecks the full address,
    // privilege and cacheability before consuming a speculative read.
    assign load_hint=xv && op==7'h03;
    assign load_guess=a+{{52{inst[31]}},inst[31:20]};
    wire [63:0] c=forward(second[19:15],xc),d=forward(second[24:20],xd);
    wire legal,jump,writes,load,store,divide,taken,legal2,taken2,writes2;
    wire [63:0] alu,alu2,div_a,div_b,quotient;
    wire int_legal,int_writes,int_load,int_store;
    exn_lane64 lane0(inst,xpc,a,b,int_legal,jump,int_writes,int_load,int_store,divide,taken,alu,div_a,div_b);
    wire fp_load,fp_store,fp_op,fp_to_x,fp_ready;
    wire [63:0] fp_value,fp_src;
    wire fp=fp_load || fp_store || fp_op;
    assign load=int_load || fp_load;
    assign store=int_store || fp_store;
    assign legal=int_legal || fp;
    assign writes=int_writes || (fp_op && fp_to_x);
    wire mfp=mv && mload && mi[6:0]==7'h07;
`ifndef EXN_RV64_FD
    assign {fp_load,fp_store,fp_op,fp_to_x,fp_ready}=5'b00001;
    assign fp_value=0;
    assign fp_src=0;
`endif
    /* verilator lint_off PINCONNECTEMPTY */
    exn_lane64 lane1(.insn(second),.pc(pc1),.a(c),.b(d),.legal(legal2),.jump(),.writes(writes2),.load(),.store(),.divide(),.branch_taken(taken2),.alu(alu2),.div_a(),.div_b());
    /* verilator lint_on PINCONNECTEMPTY */
    wire amo=op==7'h2f && (f==2 || f==3) &&
        (inst[31:27]==0 || inst[31:27]==1 || (inst[31:27]==2 && inst[24:20]==0) ||
         inst[31:27]==3 || inst[31:27]==4 || inst[31:27]==8 || inst[31:27]==12 ||
         inst[31:27]==16 || inst[31:27]==20 || inst[31:27]==24 || inst[31:27]==28);
    wire [63:0] fp_addr=a+{{52{inst[31]}},inst[31:25],fp_store ? inst[11:7] : inst[24:20]};
    wire [63:0] addr=amo ? a : (fp_load || fp_store) ? fp_addr : alu;
    wire misaligned=(load || store || amo) && |(addr[2:0] & ((3'd1<<f[1:0])-1'b1));
    // WB may wait for a precise B. Pure M-mode stores can spill past
    // a full MR without another set of GPR bypass ports. Reinsert those
    // groups in order before allowing any younger group to advance.
    reg sb_mr,sb_wb;
    reg [1:0] spill;
    wire hold_wb=sb_wb && !store_done;
    assign store_pc=mpc;
    assign sb_commit=sb_wb;
    assign sb_accept=hold_wb ? !mpair && spill!=3 : spill==0;
    wire memory_wait=(data_valid && !data_ready) || (hold_wb ? !store_push : spill!=0);
    wire [4:0] dest=mi[11:7];
    // Store data is only consumed in MEM. Capture a matching load
    // directly without extending the hit path through the address ALU.
    wire load_to_store=fast_load && mw && dest!=0 && op==7'h23 && inst[24:20]==dest;
    wire load_use=!LOAD_BYPASS && fast_load && mw && xv && dest!=0 &&
        ((op!=7'h37 && op!=7'h17 && op!=7'h6f && inst[19:15]==dest) ||
         ((op==7'h33 || op==7'h3b || op==7'h63 || op==7'h2f) && inst[24:20]==dest) ||
         (two && ((second[6:0]!=7'h37 && second[6:0]!=7'h17 && second[19:15]==dest) ||
                  ((second[6:0]==7'h33 || second[6:0]==7'h3b || second[6:0]==7'h63) && second[24:20]==dest))));
    wire trap,sys_redirect;
    wire control=jump || op==7'h63 || (two && second[6:0]==7'h63);
    wire defer=xv && (store_push || sb_mr || hold_wb || spill!=0) &&
               (trap || jump || fp || divide || op==7'h73 || op==7'h0f || (two && !legal2));
    // instret is sampled before the CSR itself retires, after all older groups.
    wire count_wait=xv && op==7'h73 && (inst[31:20]==12'hb02 || inst[31:20]==12'hc02)
                    && (mv || |valid);
    wire interlock=count_wait || memory_wait || load_use || defer || (mfp && xv && (fp || op==7'h73));
    wire mfault=store_error || (data_valid && data_ready && data_fault);
    reg dividing;
    wire div_done;
    wire start=xv && !interlock && !mfault && !halted && !rst;
    // Capture multiplier operands separately from forwarding and redirect.
    wire multiply=(op==7'h33 || op==7'h3b) && inst[31:25]==1 && !f[2];
    reg mul_ready;
    reg signed [64:0] mul_a,mul_b;
    /* verilator lint_off UNUSEDSIGNAL */
    wire signed [129:0] product=mul_a*mul_b;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [63:0] mul_result=op==7'h3b ? {{32{product[31]}},product[31:0]} :
                           f==0 ? product[63:0] : product[127:64];
    wire execution_ready=fp_ready && (!divide || div_done) && (!multiply || mul_ready);
    wire issue=start && execution_ready;
`ifdef EXN_RV64_FD
    wire [2:0] frm;
    wire [4:0] fp_flags;
    wire fp_dirty;
    exn_fp64 fpu(.clk(clk),.rst(rst),
`ifdef X1_FP_OOO
        .scalar_inst(inst),.q_valid(1'b0),.q_tag('0),.q_inst('0),.q_a('0),.q_b('0),.q_c('0),
        .flush(1'b0),.q_write('0),.q_rd('0),.q_data('0),
        .q_accept(),.q_done(),.q_dest(),.q_result(),.q_flags(),.regs(),
`else
        .inst(inst),
`endif
        .enable(|status[14:13]),.x(a),.frm(frm),
        .start(start),.commit(issue && !trap),.load_commit(mfp && !memory_wait && !mfault),
        .loaded(mem[133:70]),.single_load(mf==2),.load_rd(dest),
        .load(fp_load),.store(fp_store),.compute(fp_op),.to_x(fp_to_x),.ready(fp_ready),
        .dirty(fp_dirty),.accrued(fp_flags),.result(fp_value),.store_value(fp_src));
`endif
    wire [63:0] target,csr_value;
    wire [3:0] trap_cause;
    wire [63:0] trap_pc=store_error ? sb_pc : mfault ? mpc : xpc;
    wire write_fault=mstore || (mamo && mi[31:27]!=2);
    wire [3:0] fault_code=store_error ? 4'd7 : mfault ? (data_access ? (write_fault ? 7 : 5) : (write_fault ? 15 : 13)) :
        pf ? (access ? 1 : 12) : bad || (!legal && !amo && op!=7'h73) ? 2 :
        misaligned && amo ? (inst[31:27]==2 ? 5 : 7) : misaligned ? (store ? 6 : 4) : 0;
    wire unused_interrupt;
    exn_priv64 #(.ENABLED(PRIV)) priv_unit(
        .clk(clk),.rst(rst),.fire(issue || mfault),.pc(trap_pc),.inst(inst),.a(a),
        .fault(fault_code),.fault_addr(store_error ? sb_addr : mfault ? maddr : pf ? xpc+(split ? 64'd2 : 0) : addr),
        .timer(timer),.mtip(mtip),.msip(msip),.meip(meip),.seip(seip),
`ifdef EXN_RV64_FD
        .fp_dirty(fp_dirty),.fp_flags(fp_flags),.frm(frm),
`endif
        .page(page),.machine(machine),.execute(execute),.store(protect_write),.allow(allow),.locked(locked),
        .retire_count({2'b0,dual,retire && !dual}),.inhibit_irq(1'b0),.interrupt(unused_interrupt),.priv(priv),.satp(satp),.status(status),
        .trap(trap),.trap_cause(trap_cause),.target(target),.redirect(sys_redirect),.value(csr_value));
    wire replay_tail=two && !legal2;
    wire fence=op==7'h0f;
    assign translation_flush=issue && op==7'h73 &&
        ((f==0 && inst[31:25]==9) || (f!=0 && (inst[31:20]==12'h180 || inst[31:25]==7'h1d)));
    assign invalidate=issue && fence && f==1;
    wire resolved_taken=jump || taken || (two && taken2 && legal2);
    wire [63:0] branch_pc=jump || op==7'h63 ? {alu[63:1],1'b0} : alu2;
    wire [63:0] fallthrough=two && legal2 ? pc1+(second_short ? 64'd2 : 64'd4) : pc1;
    wire [63:0] resolved_pc=resolved_taken ? branch_pc : fallthrough;
    wire wrong=PREDICT && ex_hint[20] ? !resolved_taken || {xpc[63:21],ex_hint[19:0],1'b0}!=branch_pc :
                              resolved_taken;
    wire link_rd=inst[11:7]==1 || inst[11:7]==5;
    wire link_rs=inst[19:15]==1 || inst[19:15]==5;
    wire pop=op==7'h67 && link_rs && (!link_rd || inst[19:15]!=inst[11:7]);
    exn_ftq64 ftq(.clk(clk),.rst(rst),.clear(invalidate || translation_flush),
        .pc(pc[15:1]),.accept(fetch_valid && fetch_ready),.taken(predict),
        .target(predicted_low),.ex_hint(ex_hint),.issue(issue),.trap(trap),.flush(flush),
        .mem_fault(mfault),.store_push(store_push),.store_done(store_done),.store_error(store_error),.retire(retire),
        .control(control && !replay_tail),.conditional(control && !jump && !replay_tail),
        .call(jump && link_rd),.pop(pop),.link(pc1[20:1]),
        .direction(resolved_taken),.local_target(branch_pc[63:21]==xpc[63:21]),
        .destination(branch_pc[20:1]));
    assign flush=mfault || (issue && (trap || sys_redirect || wrong || replay_tail || fence || op==7'h73));
    assign fetch_redirect=flush || (PREDICT && predict && fetch_valid && fetch_ready);
    wire [63:0] redirect_pc=trap || sys_redirect ? target : resolved_pc;
    exn_div #(.XLEN(64)) divider(clk,rst,flush,start && divide && !dividing,
                                div_a,div_b,f[1:0],div_done,quotient);
    wire advance=!interlock && (!xv || execution_ready);
    assign fetch_valid=advance && !halted && !rst && !flush;
    always @(posedge clk) begin
        if(rst) begin
            pc<=RESET_PC; mul_ready<=0;
            halted<=0; cause<=0; dividing<=0;
            pdv<=0; idv<=0; xv<=0; mv<=0;
            sb_mr<=0; sb_wb<=0; spill<=0;
            valid<=0; paired<=0; user_pipe<=0;
        end else begin
            // Older results drain even if a younger request stalls. On
            // a late write error the buffered store and all younger groups
            // are still uncommitted. Suppress them before redirecting.
            valid[2]<=valid[1] && !hold_wb && !store_error;
            commit<=wb;
            if(!hold_wb) begin
                user_pipe[3:1]<=user_pipe[2:0];
                if(issue) user_pipe[0]<=priv==0;
                valid[1:0]<=store_error ? 2'b0 : {valid[0],mv && !memory_wait && !mfault};
                paired<={paired[1:0],mpair};
                wb<=mr; mr<=mem;
                sb_wb<=sb_mr;
                sb_mr<=store_push;
                if(store_error) begin
                    spill<=0; sb_mr<=0; sb_wb<=0;
                end else if(spill!=0) begin
                    spill<=spill-1'b1;
                    sb_mr<=1; valid[0]<=1; mr<=0; paired[0]<=0; user_pipe[1]<=0;
                end
            end else if(store_push) spill<=spill+1'b1;
            if(!memory_wait || store_error) mv<=issue && !trap;
            mul_ready<=start && multiply && !mul_ready;
            if(start && multiply && !mul_ready) begin
                mul_a<={(f==1 || f==2) && a[63],a};
                mul_b<={f==1 && b[63],b};
            end
            if(advance) begin
                xa<=ra; xb<=rb; xc<=rc; xd<=rd;
            end else begin
                xa<=snoop(inst[19:15],xa); xb<=snoop(inst[24:20],xb);
                xc<=snoop(second[19:15],xc); xd<=snoop(second[24:20],xd);
            end
            if(start && divide) dividing<=!div_done;
            if(issue) begin
                mpc<=xpc; mi<=inst; maddr<=addr; msrc<=load_to_store ? hit_result : fp_store ? fp_src : b;
                mload<=load; mstore<=store; mamo<=amo;
                mw<=writes || amo || (op==7'h73 && f!=0);
                mvalue<=fp_op ? fp_value : jump ? pc1 : op==7'h73 ? csr_value :
                    multiply ? mul_result : divide ? (op==7'h3b ? {{32{quotient[31]}},quotient[31:0]} : quotient) : alu;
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
                    pd<={short1,fetch_access,fetch_split,fetch_fault,short0 && bad0,pair,short0,pc,i0,i1};
                    pc<=PREDICT && predict ? {pc[63:21],predicted_low,1'b0} : next_fetch;
                end
            end
        end
    end
endmodule
