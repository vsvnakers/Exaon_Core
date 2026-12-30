// X1 integer OoO core. R and P are powers of two. ROB pointers include
// a wrap bit, and physical register zero always denotes x0.
module x1_core import x1_pkg::*; #(
    parameter int W=4, R=64, P=128, IQ=32, LD=2, ST=1, MUL=1,
    parameter int LQ=24, SQ=16, M=16, INDEX=8,
    parameter bit SPECULATE=1, CLUSTER=0, PAIR_DEP=1,
    parameter bit BALANCE=1, RESERVE=1, FAST=1,
    parameter bit ADVANCED=1, PREDICT=1, FOLD=1, PREFETCH=1,
    parameter word_t BASE=64'h80000000, LIMIT=64'h80400000,
    parameter word_t RESET_PC=BASE,
    parameter int BANK_BITS=4,
    // Preserve the retirement trace for direct simulation. The shared
    // differential harness opts in explicitly even with SYNTHESIS set.
`ifdef SYNTHESIS
    parameter bit TRACE_VALUES=0
`else
    parameter bit TRACE_VALUES=1
`endif
)(
    input logic clk,rst,irq,
`ifdef EXN_X1_SYSTEM
    input logic mtip,msip,seip,
    output logic [1:0] priv,
    output logic [7:0] arlen,
    output logic [2:0] arsize,
    output logic io_read,read_code,
`endif
    input word_t timer,
    output logic arvalid,rready,awvalid,wvalid,bready,
    output word_t araddr,awaddr,wdata,
    output logic [7:0] wstrb,
    output logic [2:0] awsize,
    input logic arready,rvalid,rlast,awready,wready,bvalid,
    input logic [1:0] rresp,bresp,
    input logic [4:0] rid,bid,
    input word_t rdata,
    output logic [3:0] commits,
    output decode_t retired[W],
    output word_t values[W],addresses[W],
    output logic [3:0] exception,
    output logic take_irq,
    output word_t fault_pc,
    output logic [3:0] issued,
    output logic replay,reordered,missed,branch,conflict,forwarded,
    output logic [7:0] outstanding,
    output logic [3:0] folded,
    output logic [15:0] occupancy
);
    localparam int B=$clog2(R), T=$clog2(P);
    localparam int K=BANK_BITS, NB=1<<K;
    typedef logic [B:0] seq_t;
    typedef logic [B-1:0] rid_t;
    typedef logic [T-1:0] tag_t;
    typedef struct packed {
        decode_t u;
        tag_t a,b,d,old;
        prediction_t prediction;
    } entry_t;
    typedef struct packed {
        tag_t alloc;
        seq_t loads,stores;
    } check_t;
    initial begin
        if(K<1 || K>=T || W<2 || W>8 || (CLUSTER && W%2!=0) || R<(2*W) || (R&(R-1))!=0 || IQ>R || IQ<W ||
           P<64 || (P&(P-1))!=0 || LD<1 || ST<1 || MUL<1 ||
           M<2 || M>128 || (M&(M-1))!=0) $fatal(1,"invalid X1 configuration");
    end

    // Only the head window can issue or observe completions. Older
    // requests in flight keep absolute slot IDs while this window slides.
    typedef struct packed {
        logic done,waiting,taken,violation;
        logic [3:0] fault;
        logic [5:0] offender;
        word_t address,store_data,resolved;
`ifdef X1_FP_OOO
        logic [4:0] flags;
`endif
    } status_t;
    typedef struct packed {entry_t e; logic folded;} record_t;
    localparam int I=$clog2(IQ);
    typedef logic [I-1:0] age_t;
    entry_t rob[IQ];
    status_t meta[IQ];
    // A violated load learns which older store PC to wait for. Hash
    // aliases may add stalls. The address check below still catches misses.
    logic [255:0] wait_store,wait_all;
    logic [5:0] dependency[256];
    seq_t head,tail,ld_head,ld_tail,st_head,st_tail;
    wire [B:0] used=tail-head;
    wire [B-1:0] h=head[B-1:0];
    assign occupancy=16'(used);
    tag_t rat[32],committed[32],free_list[P];
    tag_t alloc,release_ptr;
    // Unwritten FIFO positions have deterministic reset values. Keep
    // reset out of the data RAM so it has only real write ports.
    logic [P-1:0] initialized;
    function automatic tag_t free_at(input tag_t ptr);
        tag_t t;
        t=ptr+tag_t'(32);
        return initialized[ptr] ? free_list[ptr] : t ^ tag_t'(t>>K & tag_t'(NB-1));
    endfunction
    typedef logic [K-1:0] bank_t;
    word_t csr_src,bank_data[NB];
    tag_t bank_dest[NB];
    logic [NB-1:0] bank_we;
    // A second result can bypass now and occupy the physical port on
    // the next cycle. Drain even across recovery for committed producers.
    tag_t queued[NB],spill[NB];
    word_t queued_data[NB],spill_data[NB];
    logic [P-1:0] ready;
    check_t checkpoint[8];
    tag_t snapshot[8][32];
    logic [3:0] cp_head,cp_tail;
    logic serial_pending;

    // A store cannot be observed externally until every older instruction
    // is irrevocable. Hold AW and W independently until the matching B.
    logic ext_start,ext_busy,ext_done,ext_probe,ext_write,fp_dirty,fp_enable;
    logic [2:0] frm;
    logic [4:0] fp_flags;
    logic [3:0] ext_fault;
    word_t ext_a,ext_b,ext_addr,ext_result,ext_data;
    logic [7:0] ext_mask;
    logic serial_dirty;
    logic [4:0] serial_flags;
`ifdef X1_FP_OOO
    localparam int FN=IQ<8 ? IQ : 8;
    fp_request_t fp_req,fp_next;
    fp_commit_t fp_commit;
    logic fp_accept,fp_return,fp_issue,fp_illegal;
    logic [7:0] fp_dest;
    logic [4:0] fp_status;
    word_t fp_regs[32],fp_value;
    rid_t fp_slot;
    ins_t fp_ins[FN];
    word_t fp_operand[FN],fp_results[FN],fp_store_data[IQ],rr_store[W];
    logic [IQ-1:0] fp_available;
    logic [FN-1:0] fp_done,fp_waiting,fp_fault,fp_store_ready;
    for(genvar k=0;k<IQ;k++) begin : fp_view
        if(k<FN) begin
            assign fp_ins[k]=rob[k].u.ins;
            assign fp_done[k]=meta[k].done;
            assign fp_waiting[k]=meta[k].waiting;
            assign fp_fault[k]=meta[k].fault!=0;
            assign fp_results[k]=meta[k].store_data;
            assign fp_store_data[k]=fp_operand[k];
            assign fp_available[k]=fp_store_ready[k];
        end else begin
            assign fp_store_data[k]=0;
            assign fp_available[k]=0;
        end
    end
`endif
    wire store=used!=0 && pipe_store(rob[0].u.ins) && meta[0].done && meta[0].fault==0;
    logic aw_sent,w_sent;
    // An unblocked retirement prefix may launch its following store
    // on the same edge. No later store can pass a pending B response.
    age_t send_id;
    logic launch;
    wire ram=meta[send_id].address>=BASE && meta[send_id].address<LIMIT;
`ifdef EXN_X1_SYSTEM
    // All system writes are translated by the head LSU. Do not feed the
    // speculative send index back into the SoC's local slave selection.
    wire ext_ram=ext_addr>=BASE && ext_addr<LIMIT;
    assign awvalid=ext_write && !aw_sent && !rst;
    assign wvalid=ext_write && !w_sent && !rst;
    assign awaddr=ext_ram ? {ext_addr[63:3],3'b0} : ext_addr;
    assign awsize=ext_ram ? 3 : {1'b0,rob[0].u.ins[13:12]};
    assign wdata=ext_data;
    assign wstrb=ext_mask;
`else
    assign awvalid= (launch || ext_write) && !aw_sent && !rst;
    assign wvalid= (launch || ext_write) && !w_sent && !rst;
    wire ext_ram=ext_addr>=BASE && ext_addr<LIMIT;
    assign awsize=ext_write ? (ext_ram ? 3 : {1'b0,rob[0].u.ins[13:12]}) :
                  ram ? 3 : {1'b0,rob[send_id].u.ins[13:12]};
    assign awaddr=ext_write ? (ext_ram ? {ext_addr[63:3],3'b0} : ext_addr) : ram ? {meta[send_id].address[63:3],3'b0} : meta[send_id].address;
    assign wdata=ext_write ? ext_data : meta[send_id].store_data;
    assign wstrb=ext_write ? ext_mask : mask(meta[send_id].address,rob[send_id].u.ins[13:12]);
`endif
    assign bready=aw_sent && w_sent;
    wire ack=bready && bvalid;
    wire write_error=ack && (|bresp || |bid);
    wire store_ok=ack && !write_error;
    always_ff @(posedge clk) begin
        if(rst || ack) begin aw_sent<=0; w_sent<=0; end
        else begin
            if(awvalid && awready) aw_sent<=1;
            if(wvalid && wready) w_sent<=1;
        end
    end

    // A system instruction is isolated at the head. No younger effects
    // can escape a synchronous exception or an external interrupt.
    decode_t current;
    wire qualified=used!=0 && (meta[0].done || ext_done) && !rst;
    // Interrupts may preempt an unstarted head operation. Once issued,
    // a serial operation consumes its response and retires indivisibly.
    wire before_ext=!rst && used!=0 && special(rob[0].u.ins) && !ext_busy;
    always_comb current=qualified || before_ext ? rob[0].u : '0;
    word_t csr_value,trap_target;
    assign fault_pc=current.pc;
    wire can_interrupt=before_ext || (qualified && !store && !ext_busy);
    wire [3:0] head_fault=ext_done ? ext_fault : write_error && !ext_write ? 4'd7 : qualified ? meta[0].fault : 4'd0;
`ifdef EXN_X1_SYSTEM
    word_t satp,status,data_va;
    logic [63:12] page;
    logic machine,execute_page,protect_write,allow,locked,priv_trap,interrupt;
    logic [3:0] cause;
    wire word_t tval=ext_done ? data_va :
        current.fault==1 || current.fault==12 ? current.pc+(current.compressed ? 2 : 0) : meta[0].address;
    wire sys_fire=qualified || (before_ext && interrupt);
    wire ret_priv;
    assign fp_enable=|status[14:13];
    assign take_irq=interrupt && sys_fire;
    assign exception=sys_fire && priv_trap && !interrupt ? cause : 0;
    exn_priv64 csr(.clk,.rst,.timer,.fire(sys_fire),.pc(current.pc),.inst(current.ins),.a(csr_src),
        .fault(head_fault),.fault_addr(tval),.mtip,.msip,.meip(irq),.seip,
        .retire_count(commits),.inhibit_irq(!can_interrupt),.interrupt,
        .page,.machine,.execute(execute_page),.store(protect_write),.allow,.locked,
`ifdef EXN_RV64_FD
        .fp_dirty,.fp_flags,.frm,
`endif
        .priv,.satp,.status,.trap(priv_trap),.trap_cause(cause),.target(trap_target),
        .redirect(ret_priv),.value(csr_value));
`ifndef EXN_RV64_FD
    assign frm=0;
`endif
    wire flush_translation=qualified && current.ins[6:0]==7'h73 &&
        (current.ins[31:25]==9 || current.ins[31:20]==12'h180 || current.ins[31:25]==7'h1d);
`else
    wire ret_priv=current.ins==32'h30200073;
    wire flush_translation=0;
    x1_csr csr(.clk,.rst,.timer,.commits,.u(current),.src(csr_src),
        .fp_dirty,.fp_flags,.fp_enable,.frm,
        .tval(ext_done ? ext_addr : current.fault==1 || current.ins==32'h100073 ? current.pc : meta[0].address),
        .fault(head_fault),
        .irq,.enable_irq(can_interrupt),.take_irq,.exception,.value(csr_value),.trap_pc(trap_target));
`endif
    wire trap=take_irq || exception!=0;
    wire fence_i=qualified && current.ins[6:0]==7'h0f && current.ins[14:12]==1;
    assign replay=qualified && meta[0].violation && !trap;
    wire restart=replay || trap || fence_i || (qualified && ret_priv);
    logic [3:0] freed,ret_load,ret_store;
    tag_t recycle[W];
    decode_t train_u;
    word_t train_target;
    prediction_t train_pred;
    logic train_taken;
    always_comb begin : retire
        logic stop;
        entry_t e;
        send_id=0; launch=store;
        stop=trap; commits=0; freed=0; ret_load=0; ret_store=0;
        branch=0; train_u='0; train_pred='0; train_target=0; train_taken=0;
        for(int k=0;k<W;k++) begin
            e=rob[k];
            retired[k]=e.u; addresses[k]=k==0 && ext_done ? ext_addr : meta[k].address; recycle[k]=0;

            if(seq_t'(k)>=used || (!meta[k].done && !(k==0 && ext_done)) || meta[k].fault!=0 || meta[k].violation || rst ||
                (serial(e.u.ins) && k!=0) || (control(e.u.ins) && branch)) stop=1;
            if(pipe_store(e.u.ins) && (k!=0 || !store_ok)) begin
                if(FAST && !stop && !store) begin launch=1; send_id=age_t'(k); end
                stop=1;
            end
            if(!stop) begin
                commits=commits+1'b1;
                if(e.d!=0) begin
                    recycle[freed[$clog2(W)-1:0]]=e.old;
                    freed=freed+1'b1;
                end
                if(pipe_load(e.u.ins)) ret_load=ret_load+1'b1;
                if(pipe_store(e.u.ins)) ret_store=ret_store+1'b1;
                if(control(e.u.ins)) begin
                    branch=1; train_u=e.u; train_pred=e.prediction;
                    train_target=meta[k].resolved; train_taken=meta[k].taken;
                end
                if(serial(e.u.ins)) stop=1;
            end
        end
    end

`ifdef X1_FP_OOO
    // Register operands before entering CVFPU. Accept a new operation on
    // the same edge as the previous input handshake, or hold on backpressure.
    wire fp_space=!fp_req.valid || fp_accept;
    always_ff @(posedge clk) begin
        if(rst || restart) fp_req.valid<=0;
        else if(fp_space) fp_req<=fp_next;
    end
    x1_fp_queue #(.B(B),.N(FN)) fp_queue(
        .clk,.rst,.flush(restart),.enable(fp_enable),.frm,.head(h),.used,.ins(fp_ins),
        .done(fp_done),.waiting(fp_waiting),.fault(fp_fault),.results(fp_results),.regs(fp_regs),
        .accept(fp_space),.returning(fp_return),.dest(fp_dest),.value(fp_value),
        .request(fp_next),.issue(fp_issue),.illegal(fp_illegal),.slot(fp_slot),
        .store_ready(fp_store_ready),.store_data(fp_operand));
    always_comb begin
        fp_commit='0;
        fp_flags=serial_flags;
        for(int j=0;j<W;j++) if(j<commits && (fp_math(retired[j].ins) ||
                (fp_memory(retired[j].ins) && !retired[j].ins[5]))) begin
            fp_commit.valid[j]=1;
            fp_commit.dest[j]=retired[j].ins[11:7];
            fp_commit.data[j]=meta[j].store_data;
            fp_flags|=meta[j].flags;
        end
        fp_dirty=serial_dirty || |fp_commit.valid;
    end
`else
    assign fp_dirty=serial_dirty;
    assign fp_flags=serial_flags;
`endif

    logic fetch,ihit,ierr,consume;
    word_t fetch_pc,fetch_next;
    logic [511:0] iline;
    decode_t incoming[W];
    logic [3:0] count;
    prediction_t hint,restore;
    wire redirect=restart || missed;
    logic early_miss,early_sent;
    prediction_t early_restore;
    wire fetch_redirect=flush_translation || restart || (missed && !early_sent) || early_miss;
    word_t fetch_pa;
    logic fetch_ok,cache_error,cache_ar,cache_r;
    word_t cache_bus;
    logic [3:0] fetch_fault;
`ifdef EXN_X1_SYSTEM
    logic cache_code;
    logic translate,translated,protect_store,walk_ar,walk_r,io_ar,io_r;
    logic [2:0] io_size;
    logic [3:0] translation_fault;
    word_t physical,walk_addr;
    wire bad_read=|rid || |rresp || !rlast;
    x1_mmu #(.BASE(BASE),.LIMIT(LIMIT)) mmu(.clk,.rst,.flush(flush_translation || restart),
        .fetch(fetch && !ext_busy),.access(translate),.store(protect_store),.empty(outstanding==0),
        .fetch_va(fetch_pc),.data_va,.satp,.status,.priv,.physical,.ready(translated),.fault(translation_fault),
        .page,.machine,.execute(execute_page),.protect_write,.allow,
        .walk_ar,.walk_r,.walk_addr,.arready,.rvalid,.bad(bad_read),.rdata);
    assign fetch_ok=!ext_busy && translated && translation_fault==0;
    assign fetch_pa=physical;
    assign fetch_fault=cache_error ? 1 : translation_fault;
    assign ierr=cache_error || (!ext_busy && translated && translation_fault!=0);
    assign io_read=io_ar || io_r;
    assign read_code=cache_ar && cache_code;
    assign arlen=io_read || walk_ar || walk_r ? 0 : 7;
    assign arsize=io_read ? io_size : 3;
    assign araddr=io_read ? ext_addr : walk_ar || walk_r ? walk_addr : cache_bus;
    assign arvalid=io_ar || walk_ar || cache_ar;
    assign rready=io_r || walk_r || cache_r;
`else
    assign fetch_ok=!ext_busy;
    assign fetch_pa=fetch_pc;
    assign fetch_fault=1;
    assign ierr=cache_error;
    assign araddr=cache_bus;
    assign arvalid=cache_ar;
    assign rready=cache_r;
`endif
    x1_front #(.W(W),.RESET_PC(RESET_PC),.FAST(FAST),.ADVANCED(ADVANCED),.PREDICT(PREDICT)) front(
        .clk,.rst,.redirect(fetch_redirect),.restore(early_miss ? early_restore : restore),.fetch_pc,.fetch_next,.request(fetch),.hit(ihit && fetch_ok),.error(ierr),.fetch_fault,.line(iline),
        .bundle(incoming),.prediction(hint),.count,.consume,
        .train(branch),.actual(train_taken),.retired(train_u),.original(train_pred),.resolved(train_target));

    // Rename in program order, including intra-group RAW and WAW. The
    // free FIFO holds every uncommitted allocation until retirement moves
    // the architectural boundary. A branch need only save its read pointer.
    tag_t renamed[32];
    entry_t insert[W];
    logic [3:0] writes,new_load,new_store,nfold;
    logic new_branch,new_serial;
    logic [W-1:0] fold,fold_request;
    word_t folded_value[W];
    // Swap one duplicate bank with the first unused FIFO slot. Both
    // sides of the permutation survive a branch or trap pointer rollback.
    wire [T-1:0] available=release_ptr-alloc;
    tag_t candidates[W],allocation[W],spare;
    logic [3:0] demand,victim;
    logic exchange;
    always_comb begin : choose_banks
        logic [NB-1:0] seen;
        logic duplicate;
        seen=0; demand=0; duplicate=0; victim=0;
        for(int j=0;j<W;j++) begin
            if(j<count && destination(incoming[j].ins)!=0) demand=demand+1'b1;
            candidates[j]=free_at(alloc+tag_t'(j));
        end
        spare=free_at(alloc+tag_t'(demand));
        for(int j=0;j<W;j++) if(j<demand) begin
            if(seen[bank_t'(candidates[j])]) begin duplicate=1; victim=4'(j); end
            seen[bank_t'(candidates[j])]=1;
        end
        exchange=BALANCE && tag_t'(demand)<available && duplicate && !seen[bank_t'(spare)];
        for(int j=0;j<W;j++) allocation[j]=exchange && victim==j[3:0] ? spare : candidates[j];
    end
    always_comb begin : rename
        ins_t ins,prev;
        tag_t d,a;
        logic [4:0] rd;
        writes=0; new_load=0; new_store=0; new_branch=0; new_serial=0;
        fold_request=0; prev=0;
        for(int i=0;i<32;i++) renamed[i]=rat[i];
        for(int j=0;j<W;j++) begin
            ins=incoming[j].ins;
            rd=destination(ins);
            a=renamed[first(ins)];
            d=rd==0 ? 0 : allocation[writes[$clog2(W)-1:0]];
            insert[j]='{incoming[j],a,renamed[second(ins)],d,renamed[rd],hint};
            // Bypass an adjacent move when the source mapping is still
            // live. Both destinations still allocate, execute and retire.
            if(FAST && j>0 && prev[6:0]==7'h13 && prev[14:12]==0 && prev[31:20]==0 &&
               prev[11:7]!=0 && prev[19:15]!=prev[11:7]) begin
                if(first(ins)==prev[11:7]) insert[j].a=renamed[prev[19:15]];
                if(second(ins)==prev[11:7]) insert[j].b=renamed[prev[19:15]];
            end
            folded_value[j]=0;
            if(j<count) begin
                if(rd!=0) begin
                    if(FOLD && incoming[j].fault==0) begin
                        if(ins[6:0]==7'h37 || ins[6:0]==7'h17) begin
                            fold_request[j]=1;
                            folded_value[j]=sext32({ins[31:12],12'b0})+
                                (ins[6:0]==7'h17 ? incoming[j].pc : 0);
                        end else if(ins[6:0]==7'h13 && ins[14:12]==0) begin
                            if(a==0) begin
                                fold_request[j]=1;
                                folded_value[j]={{52{ins[31]}},ins[31:20]};
                            end
                            if(j>0 && (prev[6:0]==7'h37 || prev[6:0]==7'h17) &&
                               prev[11:7]!=0 && prev[11:7]==ins[19:15]) begin
                                fold_request[j]=1;
                                folded_value[j]=folded_value[j-1]+{{52{ins[31]}},ins[31:20]};
                            end
                        end
                    end
                    renamed[rd]=d;
                    writes=writes+1'b1;
                end
                if(pipe_load(ins)) new_load=new_load+1'b1;
                if(pipe_store(ins)) new_store=new_store+1'b1;
                if(control(ins)) new_branch=1;
                if(serial(ins)) new_serial=1;
            end
            prev=ins;
        end
    end
    assign folded=consume ? nfold : 0;
    assign consume=!rst && !redirect && !serial_pending && count!=0 &&
        used+seq_t'(count)<=seq_t'(R) && tag_t'(writes)<=available &&
        (!new_branch || cp_tail-cp_head!=4'd8) &&
        ld_tail-ld_head+seq_t'(new_load)<=seq_t'(LQ) && st_tail-st_head+seq_t'(new_store)<=seq_t'(SQ);

    // Wakeup and select use the physical ready vector plus the two
    // in-flight bundles. Predictions get validated at register read.
    typedef logic [$clog2(W)-1:0] lane_t;
    rid_t pick[W],rr_slot[W],slot[W];
    entry_t rr_u[W],ex_u[W];
    logic [W-1:0] chosen,rr_valid,rr_pass,valid;
    logic [W-1:0] rr_ooo,ex_ooo;
    logic [P-1:0] waking;
    logic [R-1:0] active;
    logic divide_pending;
    logic [2*W-1:0] rd_req,rd_grant,rd_forward;
    tag_t rd_tag[2*W];
    word_t rd_value[2*W],op_a[W],op_b[W];
    logic div_issue,div_busy,div_done,div_wait,div_write,branch_issue;
    tag_t div_dest,mul_dest[MUL];
    logic div_word;
    rid_t div_slot,br_slot,l_slot[LD],mul_slot[MUL];
    lane_t div_lane,br_lane,l_lane[LD],mul_lane[MUL],st_lane[ST];
    seq_t br_age,l_age[LD],st_age[ST];
    logic [LD-1:0] l_issue;
    logic [LD-1:0] probe,l_hit,l_join,l_full,l_misaligned,l_access;
    logic [MUL-1:0] m_issue;
    logic [ST-1:0] st_issue;
    word_t quotient;
    logic read_collision,write_collision,late_operand;
    always_comb begin : inflight
        active='0; waking='0;
        for(int j=0;j<LD;j++) if(FAST && l_issue[j] && (!probe[j] || l_hit[j]))
            waking[ex_u[l_lane[j]].d]=1;
        divide_pending=div_busy || div_issue;
        if(FAST && div_write && div_dest!=0) waking[div_dest]=1;
        for(int j=0;j<W;j++) begin
            if(valid[j]) begin
                active[slot[j]]=1;
                if(ex_u[j].d!=0 && !special(ex_u[j].u.ins) && (!FAST || (ex_u[j].u.ins[6:0]!=7'h03 &&
                        !(muldiv(ex_u[j].u.ins) && ex_u[j].u.ins[14]))))
                    waking[ex_u[j].d]=1;
            end
            if(rr_pass[j]) begin
                active[rr_slot[j]]=1;
                if(rr_u[j].d!=0 && !special(rr_u[j].u.ins) && (!FAST || !muldiv(rr_u[j].u.ins))) waking[rr_u[j].d]=1;
                if(muldiv(rr_u[j].u.ins) && rr_u[j].u.ins[14]) divide_pending=1;
            end
        end
    end
    typedef logic [IQ-1:0] requests_t;
    requests_t loads_wanted,stores_wanted,muls_wanted,divs_wanted,alu_wanted;
    requests_t skip_older;
    always_comb begin : wakeup
        logic skip,older_store,older_branch,blocked;
        logic [63:0] pending_stores;
        logic is_load,is_store,is_branch,is_mul,is_div,eligible;
        rid_t id;
        entry_t e;
        pending_stores=0; older_store=0; older_branch=0; skip=0;
        loads_wanted=0; stores_wanted=0; muls_wanted=0; divs_wanted=0; alu_wanted=0;
        for(int k=0;k<IQ;k++) begin
            id=h+rid_t'(k); e=rob[k];
            is_load=pipe_load(e.u.ins);
            is_store=pipe_store(e.u.ins);
            is_branch=control(e.u.ins);
            is_mul=muldiv(e.u.ins) && !e.u.ins[14];
            is_div=muldiv(e.u.ins) && e.u.ins[14];
            eligible=k<used && !meta[k].done && !meta[k].waiting && !active[id];
            blocked=!SPECULATE ? older_store : wait_store[e.u.pc[8:1]] &&
                    (PAIR_DEP && !wait_all[e.u.pc[8:1]] ?
                     pending_stores[dependency[e.u.pc[8:1]]] : older_store);
            if(eligible && !fp_math(e.u.ins) && (ready[e.a] || waking[e.a]) && (ready[e.b] || waking[e.b]) &&
               (!serial(e.u.ins) || k==0)) begin
                if(is_load) loads_wanted[k]=!blocked;
                else if(is_store) begin
`ifdef X1_FP_OOO
                    stores_wanted[k]=!fp_memory(e.u.ins) || fp_available[k];
`else
                    stores_wanted[k]=1;
`endif
                end
                else if(is_mul) muls_wanted[k]=!older_branch;
                else if(is_div) divs_wanted[k]=!older_branch && !divide_pending;
                else alu_wanted[k]=!is_branch || !older_branch;
            end
            skip_older[k]=skip;
            if(k<used && !meta[k].done && !active[id] &&
               !(alu_wanted[k] || loads_wanted[k] || stores_wanted[k] ||
                 muls_wanted[k] || divs_wanted[k])) skip=1;
            // An older store advancing through RR or EX publishes its
            // address before a newly selected load reaches EX.
            if(eligible && is_store) begin
                older_store=1;
                pending_stores[e.u.pc[6:1]]=1;
            end
            if(eligible && is_branch) older_branch=1;
        end
    end
    x1_select #(.W(W),.B(B),.IQ(IQ),.LD(LD),.ST(ST),.MUL(MUL),.CLUSTER(CLUSTER)) select_issue(
        .clk,.clear(rst || restart || missed),.h,.loads_wanted,.stores_wanted,.muls_wanted,
        .divs_wanted,.alu_wanted,.skip_older,.chosen,.pick,.rr_valid,.rr_slot,.rr_ooo);
    for(genvar j=0;j<W;j++) begin : operands
        // An early consumer whose value is still in flight has to
        // forward or retry, so it need not occupy a physical read port.
        assign rd_req[2*j]=rr_valid[j] && ready[rr_u[j].a];
        assign rd_req[2*j+1]=rr_valid[j] && ready[rr_u[j].b];
        assign rd_tag[2*j]=rr_u[j].a;
        assign rd_tag[2*j+1]=rr_u[j].b;
    end
    word_t prf_value[2*W];
    logic [2*W-1:0] prf_grant,prf_forward;
    for(genvar j=0;j<2*W;j++) begin : extra_bypass
        wire bank_t b=bank_t'(rd_tag[j]);
        wire f=RESERVE && rd_tag[j]!=0 && rd_tag[j]==spill[b];
        assign rd_forward[j]=prf_forward[j] || f;
        assign rd_grant[j]=prf_grant[j] || f;
        assign rd_value[j]=f ? spill_data[b] : prf_value[j];
    end
    x1_prf #(.T(T),.K(K),.N(2*W)) registers(
        .clk,.rst,.request(rd_req),.tag(rd_tag),.grant(prf_grant),.forward(prf_forward),
        .value(prf_value),.we(bank_we),.dest(bank_dest),.data(bank_data));

    // Reserve EX and multiply return slots separately. The divider
    // holds its result until a free cycle. Stop adding conflicting EX
    // writers while an already-issued multiply drains.
    rid_t dividing;
    always_comb begin : read_registers
        logic [NB-1:0] reserved,later,full;
        logic unavailable,no_port,collision,is_long,is_div;
        bank_t bank;
        reserved=0; later=0; full=0;
        for(int b=0;b<NB;b++) full[b]=!RESERVE || spill[b]!=0;
        if(div_dest!=0 && (RESERVE ? (div_done || div_wait) : div_busy && !div_done))
            begin reserved[bank_t'(div_dest)]=1; full[bank_t'(div_dest)]=1; end
        for(int j=0;j<W;j++) if(valid[j] && muldiv(ex_u[j].u.ins) &&
                (!RESERVE || !ex_u[j].u.ins[14]) && ex_u[j].d!=0)
            reserved[bank_t'(ex_u[j].d)]=1;
        if(!RESERVE) later=reserved;
        read_collision=0; write_collision=0; late_operand=0;
        for(int j=0;j<W;j++) begin
            bank=bank_t'(rr_u[j].d);
            no_port=!(&rd_grant[2*j+:2]);
            unavailable=(!ready[rr_u[j].a] && !rd_forward[2*j]) ||
                        (!ready[rr_u[j].b] && !rd_forward[2*j+1]);
            is_long=RESERVE && muldiv(rr_u[j].u.ins);
            is_div=is_long && rr_u[j].u.ins[14];
            collision=rr_u[j].d!=0 && !is_div && (is_long ? later[bank] : reserved[bank] && full[bank]);
            rr_pass[j]=rr_valid[j] && !no_port && !unavailable && !collision;
            if(rr_pass[j] && rr_u[j].d!=0 && !is_div) begin
                if(is_long) later[bank]=1;
                else begin
                    if(reserved[bank]) full[bank]=1;
                    reserved[bank]=1;
                end
            end
            // Count denied physical reads only. An unready tag waits for
            // the bypass and did not request a bank in the first place.
            if(|(rd_req[2*j+:2] & ~rd_grant[2*j+:2])) read_collision=1;
            if(rr_valid[j] && collision) write_collision=1;
            if(rr_valid[j] && unavailable) late_operand=1;
        end
    end
    always_ff @(posedge clk) begin
        if(rst || restart || missed) begin
            valid<=0;
        end else begin
            valid<=rr_pass;
            ex_ooo<=rr_ooo;
            for(int j=0;j<W;j++) begin
                if(chosen[j]) rr_u[j]<=rob[age_t'(pick[j]-h)];
`ifdef X1_FP_OOO
                if(chosen[j]) rr_store[j]<=fp_store_data[age_t'(pick[j]-h)];
`endif
                if(rr_pass[j]) begin
                    slot[j]<=rr_slot[j]; ex_u[j]<=rr_u[j];
                    op_a[j]<=rd_value[2*j];
`ifdef X1_FP_OOO
                    op_b[j]<=fp_memory(rr_u[j].u.ins) ? rr_store[j] : rd_value[2*j+1];
`else
                    op_b[j]<=rd_value[2*j+1];
`endif
                end
            end
        end
    end
    // Redirect fetch on an accepted conditional branch one edge before
    // EX restores the checkpoint. EX remains the sole recovery authority.
    always_comb begin : early_branch
        ins_t i;
        logic taken_now;
        early_miss=0; early_restore='0;
        for(int j=0;j<W;j++) begin
            i=rr_u[j].u.ins;
            case(i[14:13])
                2: taken_now=($signed(rd_value[2*j])<$signed(rd_value[2*j+1])) ^ i[12];
                3: taken_now=(rd_value[2*j]<rd_value[2*j+1]) ^ i[12];
                default: taken_now=(rd_value[2*j]==rd_value[2*j+1]) ^ i[12];
            endcase
            if(FAST && !redirect && rr_pass[j] && i[6:0]==7'h63 && i[14:13]!=1) begin
                early_restore=rr_u[j].prediction;
                early_restore.history={rr_u[j].prediction.history[30:0],taken_now};
                early_restore.target=taken_now ?
                    rr_u[j].u.pc+{{51{i[31]}},i[31],i[7],i[30:25],i[11:8],1'b0} : nextpc(rr_u[j].u);
                early_miss=early_restore.target!=rr_u[j].prediction.target;
            end
        end
    end
    always_ff @(posedge clk) early_sent<=!rst && early_miss;

    // Ages change while a bundle is in flight. Recompute relative to
    // the current head to compare against the correct older stores.
    always_comb begin : route_execute
        int nl,ns,nm;
        ins_t i;
        nl=0; ns=0; nm=0;
        branch_issue=0; br_slot=0; br_age=0; br_lane=0;
        div_issue=0; div_slot=0; div_lane=0;
        l_issue=0; st_issue=0; m_issue=0;
        issued=0; reordered=0;
        for(int j=0;j<LD;j++) begin l_slot[j]=0; l_age[j]=0; l_lane[j]=0; end
        for(int j=0;j<ST;j++) begin st_age[j]=0; st_lane[j]=0; end
        for(int j=0;j<MUL;j++) begin mul_slot[j]=0; mul_lane[j]=0; end
        for(int j=0;j<W;j++) begin
            i=ex_u[j].u.ins;
            if(valid[j]) begin
                issued=issued+1'b1;
                if(ex_ooo[j]) reordered=1;
                if(control(i)) begin
                    branch_issue=1; br_slot=slot[j]; br_lane=lane_t'(j);
                    br_age={1'b0,rid_t'(slot[j]-h)};
                end
                if(muldiv(i) && i[14]) begin
                    div_issue=1; div_slot=slot[j]; div_lane=lane_t'(j);
                end
                if(muldiv(i) && !i[14]) begin
                    m_issue[nm]=1; mul_slot[nm]=slot[j]; mul_lane[nm]=lane_t'(j); nm++;
                end
                if(pipe_load(i)) begin
                    l_issue[nl]=1; l_slot[nl]=slot[j]; l_lane[nl]=lane_t'(j);
                    l_age[nl]={1'b0,rid_t'(slot[j]-h)}; nl++;
                end
                if(pipe_store(i)) begin
                    st_issue[ns]=1; st_lane[ns]=lane_t'(j);
                    st_age[ns]={1'b0,rid_t'(slot[j]-h)}; ns++;
                end
            end
        end
    end
    word_t result[W],target[W];
    logic [W-1:0] legal,direction;
    for(genvar j=0;j<W;j++) begin : execute
        wire [31:0] ins=ex_u[j].u.ins;
        word_t alu;
        wire jump,conditional;
        /* verilator lint_off PINCONNECTEMPTY */
        wire [31:0] lane_ins=fp_memory(ins) ? (ins & ~32'h4) : ins;
        exn_lane64 lane(.insn(lane_ins),.pc(ex_u[j].u.pc),
            .a(op_a[j]),.b(op_b[j]),.legal(legal[j]),
            .jump,.branch_taken(conditional),.alu,.writes(),.load(),.store(),.divide(),.div_a(),.div_b());
        /* verilator lint_on PINCONNECTEMPTY */
        assign result[j]=jump ? nextpc(ex_u[j].u) : alu;
        assign direction[j]=jump || conditional;
        assign target[j]=direction[j] ? {alu[63:1],1'b0} : nextpc(ex_u[j].u);
    end
    // Checkpoints are consumed in branch order. Older computations may
    // still be outstanding when the younger path is discarded.
    always_comb begin : recovery
        missed=0; restore=ex_u[br_lane].prediction;
        for(int j=0;j<W;j++) if(branch_issue && valid[j] && slot[j]==br_slot) begin
            missed=legal[j] && target[j]!=ex_u[br_lane].prediction.target;
            restore.target=target[j];
            if(ex_u[br_lane].u.ins[6:0]==7'h63)
                restore.history={ex_u[br_lane].prediction.history[30:0],direction[j]};
        end
        if(restart || flush_translation) begin
            restore='0;
            restore.target=replay ? current.pc : (fence_i || flush_translation) && !trap ? nextpc(current) : trap_target;
        end
    end

    wire [31:0] di=ex_u[div_lane].u.ins;
    wire [63:0] da=op_a[div_lane],db=op_b[div_lane];
    wire [63:0] dividend=di[3] ? {{32{!di[12] && da[31]}},da[31:0]} : da;
    wire [63:0] divisor=di[3] ? {{32{!di[12] && db[31]}},db[31:0]} : db;
    exn_div #(.XLEN(64)) divider(clk,rst,restart,div_issue,dividend,divisor,di[13:12],div_done,quotient);
    logic [MUL-1:0] m_valid;
    rid_t multiplying[MUL];
    word_t product[MUL];
    for(genvar j=0;j<MUL;j++) begin : multipliers
        wire [2:0] f=ex_u[mul_lane[j]].u.ins[14:12];
        wire [63:0] a=op_a[mul_lane[j]],b=op_b[mul_lane[j]];
        logic signed [64:0] x,y;
        wire signed [129:0] p=x*y;
        ins_t i;
        assign product[j]=i[3] ? sext32(p[31:0]) : i[14:12]==0 ? p[63:0] : p[127:64];
        always_ff @(posedge clk) if(m_issue[j]) begin
            mul_dest[j]<=ex_u[mul_lane[j]].d; i<=ex_u[mul_lane[j]].u.ins;
            x<={(f==1 || f==2) && a[63],a}; y<={f==1 && b[63],b};
        end
    end

    // RR launches the single-port L1 read. EX validates the actual
    // address, fault, forwarding mask and whether the SRAM port was free.
    logic [LD-1:0] prepare;
    word_t early_addr[LD];
    always_comb begin : launch_read
        int n;
        n=0; prepare=0;
        for(int j=0;j<LD;j++) early_addr[j]=0;
        for(int j=0;j<W;j++) if(rr_pass[j] && pipe_load(rr_u[j].u.ins)) begin
            prepare[n]=1;
            early_addr[n]=rd_value[2*j]+{{52{rr_u[j].u.ins[31]}},rr_u[j].u.ins[31:20]};
            n++;
        end
    end

    word_t l_addr[LD],l_data[LD],merge[LD],l_result[LD];
    logic [7:0] bytes[LD];
    logic refill,failure;
    logic [63:6] completed;
    // Read each store once for the whole LSU. Split byte priority into
    // local groups and a final merge, with newest matching byte winning.
    localparam int CHUNK=8, CHUNKS=(IQ+CHUNK-1)/CHUNK;
    word_t sq_word[IQ];
    logic [63:3] sq_addr[IQ];
    logic [7:0] sq_bytes[IQ];
    for(genvar k=0;k<IQ;k++) begin : store_view
        assign sq_word[k]=meta[k].store_data;
        assign sq_addr[k]=meta[k].address[63:3];
        assign sq_bytes[k]=meta[k].done && pipe_store(rob[k].u.ins) ?
            mask(meta[k].address,rob[k].u.ins[13:12]) : 0;
    end
    // The write port replaces the previous RR read. Keep acknowledged
    // RAM bytes for one more edge, below every in-window store in age.
    word_t recent_data;
    logic [63:3] recent_addr;
    logic [7:0] recent_mask;
    always_ff @(posedge clk) begin
        recent_mask<=FAST && !rst && store_ok && ram ? wstrb : 0;
        recent_addr<=awaddr[63:3];
        recent_data<=wdata;
    end
    // Compare only older stores. Youngest matching byte wins. When the
    // queue covers part of a load, merge the rest from the cache.
    for(genvar j=0;j<LD;j++) begin : loads
        wire [31:0] i=ex_u[l_lane[j]].u.ins;
        assign l_addr[j]=op_a[l_lane[j]]+{{52{i[31]}},i[31:20]};
        wire [7:0] need=mask(l_addr[j],i[13:12]);
        assign l_misaligned[j]=|(l_addr[j][2:0] & ((3'd1<<i[13:12])-1'b1));
        assign l_access[j]=l_addr[j]<BASE || l_addr[j]>=LIMIT;
        word_t group_data[CHUNKS];
        logic [7:0] group_mask[CHUNKS];
        for(genvar g=0;g<CHUNKS;g++) begin : group
            always_comb begin
                group_data[g]=0;
                group_mask[g]=0;
                for(int k=g*CHUNK;k<(g+1)*CHUNK && k<IQ;k++) begin
                    if(k<l_age[j] && sq_addr[k]==l_addr[j][63:3]) begin
                        group_mask[g]|=sq_bytes[k];
                        for(int b=0;b<8;b++) if(sq_bytes[k][b])
                            group_data[g][8*b+:8]=sq_word[k][8*b+:8];
                    end
                end
            end
        end
        always_comb begin : forwarding
            merge[j]=recent_data;
            bytes[j]=recent_addr==l_addr[j][63:3] ? recent_mask : 0;
            for(int g=0;g<CHUNKS;g++) begin
                bytes[j]|=group_mask[g];
                for(int b=0;b<8;b++) if(group_mask[g][b])
                    merge[j][8*b+:8]=group_data[g][8*b+:8];
            end
        end
        word_t merged;
        for(genvar b=0;b<8;b++) begin : byte_select
            assign merged[b*8+:8]=bytes[j][b] ? merge[j][b*8+:8] : l_data[j][b*8+:8];
        end
        assign l_full[j]=(bytes[j]&need)==need;
        assign l_result[j]=extend(merged,l_addr[j][2:0],i[14:12]);
        assign probe[j]=l_issue[j] && !l_full[j] && !l_misaligned[j] && !l_access[j] &&
                        i[14:12]!=7 && ex_u[l_lane[j]].u.fault==0 &&
                        (!fp_memory(i) || fp_enable);
    end
    assign forwarded=|(l_issue & l_full);
    // All older ROB entries have retired when a serial op reaches EX.
    // Reuse load port 0 and the acknowledged write-through store path.
    always_comb begin : serial_operands
        ext_start=0; ext_a=0; ext_b=0;
        for(int j=0;j<W;j++) if(valid[j] && special(ex_u[j].u.ins)) begin
            ext_start=1; ext_a=op_a[j]; ext_b=op_b[j];
        end
    end
    x1_serial #(.BASE(BASE),.LIMIT(LIMIT)) serial_unit(
        .clk,.rst,.restart,.start(ext_start),.commit(ext_done && commits!=0),
        .u(rob[0].u),.a(ext_a),.b(ext_b),.busy(ext_busy),.done(ext_done),
        .fault(ext_fault),.result(ext_result),.fp_enable,.frm,.fp_dirty(serial_dirty),.fp_flags(serial_flags),
`ifdef X1_FP_OOO
        .fp_req,.fp_commit,.fp_regs,.fp_value,.fp_accept,.fp_return,.fp_dest,.fp_status,
`endif
        `ifdef EXN_X1_SYSTEM
        .va(data_va),.translate,.store(protect_store),.io_ar,.io_r,.io_size,.translated,
        .arready,.rvalid,.bad(bad_read),.translation_fault,.physical,.rdata,
`endif
        .drained(outstanding==0 && !aw_sent && !w_sent),.probe(ext_probe),.addr(ext_addr),
        .hit(l_hit[0]),.joined(l_join[0]),.refill,.failure,.completed,.data(l_data[0]),
        .writing(ext_write),.payload(ext_data),.enables(ext_mask),
        .ack,.write_error,.store_ok,.store_addr(awaddr),.store_mask(wstrb));
    word_t cache_addr[LD],cache_early[LD];
    logic [LD-1:0] cache_load,cache_prepare;
    for(genvar j=0;j<LD;j++) begin : share_load_port
        assign cache_addr[j]=j==0 && ext_busy ? ext_addr : l_addr[j];
        assign cache_early[j]=j==0 && ext_busy ? ext_addr : early_addr[j];
        assign cache_load[j]=j==0 && ext_busy ? ext_probe : probe[j];
        assign cache_prepare[j]=j==0 && ext_busy ? 1'b1 : prepare[j];
    end
    x1_cache #(.LD(LD),.M(M),.INDEX(INDEX),.PREFETCH(PREFETCH),.BASE(BASE),.LIMIT(LIMIT)) cache(
        .clk,.rst,.invalidate(fence_i),.fetch(fetch && fetch_ok),.fetch_pc(fetch_pa),.fetch_next,.ihit,.ierror(cache_error),.instruction(iline),
        .prepare(cache_prepare),.early_addr(cache_early),.load(cache_load),.addr(cache_addr),
        .data(l_data),.hit(l_hit),.joined(l_join),
        .refill,.failure,.completed,.store_ok,.store_addr(awaddr),.store_value(wdata),.strb(wstrb),
`ifdef EXN_X1_SYSTEM
        .read_code(cache_code),
`endif
        .arready,.arvalid(cache_ar),.araddr(cache_bus),.rvalid,.rready(cache_r),.rdata,.rid,.rlast,.rresp,.conflict,.outstanding);

    // A store obtains its address and data together. Detect both previously
    // completed loads and loads completing on this same edge. A miss will
    // re-probe the SQ on replay, so it cannot yet be stale. Every younger
    // load already issued is within the sliding IQ window.
    logic [IQ-1:0] invalidate_load;
    logic [5:0] cause_pc[IQ];
    always_comb begin : verify_order
        rid_t id;
        word_t sa,la;
        logic completed_load;
        invalidate_load='0;
        for(int k=0;k<IQ;k++) begin
            cause_pc[k]=0;
            id=h+rid_t'(k); la=meta[k].address;
            completed_load=meta[k].done;
            for(int j=0;j<LD;j++) if(l_issue[j] && l_slot[j]==id && (!probe[j] || l_hit[j])) begin
                la=l_addr[j]; completed_load=1;
            end
            for(int j=0;j<ST;j++) begin
                sa=result[st_lane[j]];
                if(SPECULATE && st_issue[j] && k>st_age[j] && k<used && completed_load &&
                   pipe_load(rob[k].u.ins) && la[63:3]==sa[63:3] &&
                   |(mask(sa,ex_u[st_lane[j]].u.ins[13:12]) & mask(la,rob[k].u.ins[13:12]))) begin
                    invalidate_load[k]=1;
                    cause_pc[k]=ex_u[st_lane[j]].u.pc[6:1];
                end
            end
        end
    end
    // Train only at retirement. Wrong-path aliases cannot poison the table.
    // Re-executing the violating load from its own PC also squashes users.
    always_ff @(posedge clk) begin
        if(rst) begin wait_store<='0; wait_all<='0; end
        else if(replay) begin
            // A second conflict at this index implies the recorded pair
            // did not cover all producers. Avoid alternating replays.
            wait_all[current.pc[8:1]]<=wait_store[current.pc[8:1]];
            wait_store[current.pc[8:1]]<=1;
            dependency[current.pc[8:1]]<=meta[0].offender;
        end
    end

    always_comb begin : return_divide
        div_write=div_done || div_wait;
        if(RESERVE && div_dest!=0) begin
            for(int j=0;j<W;j++) if(valid[j] && !muldiv(ex_u[j].u.ins) && ex_u[j].d!=0 &&
                    bank_t'(ex_u[j].d)==bank_t'(div_dest)) div_write=0;
            for(int j=0;j<MUL;j++) if(m_valid[j] && mul_dest[j]!=0 &&
                    bank_t'(mul_dest[j])==bank_t'(div_dest)) div_write=0;
        end
    end
    always_ff @(posedge clk) begin
        div_wait<=!rst && !restart && (div_done || div_wait) && !div_write;
        if(div_issue) begin div_dest<=ex_u[div_lane].d; div_word<=di[3]; end
    end

    // Writers that have already executed take precedence. A conflicting
    // rename-time constant simply executes through the regular ALU path.
    localparam int SOURCES=W+LD+MUL+2;
    tag_t wb_tag[SOURCES];
    word_t wb_data[SOURCES];
    always_comb begin : writeback
        bank_t b;
        for(int j=0;j<W;j++) begin
            wb_tag[j]=valid[j] && !special(ex_u[j].u.ins) && !muldiv(ex_u[j].u.ins) &&
                      ex_u[j].u.ins[6:0]!=7'h03 && ex_u[j].u.ins[6:0]!=7'h73 ?
                      ex_u[j].d : 0;
            wb_data[j]=result[j];
        end
        for(int j=0;j<LD;j++) begin
            wb_tag[W+j]=l_issue[j] && (!probe[j] || l_hit[j]) ? ex_u[l_lane[j]].d : 0;
            wb_data[W+j]=l_result[j];
        end
        for(int j=0;j<MUL;j++) begin
            wb_tag[W+LD+j]=m_valid[j] ? mul_dest[j] : 0;
            wb_data[W+LD+j]=product[j];
        end
        wb_tag[SOURCES-2]=div_write ? div_dest : 0;
        wb_data[SOURCES-2]=div_word ? sext32(quotient[31:0]) : quotient;
        wb_tag[SOURCES-1]=commits!=0 && (ext_done || current.ins[6:0]==7'h73) ? rob[0].d : 0;
        wb_data[SOURCES-1]=ext_done ? ext_result : csr_value;
        bank_we=0; fold=0; nfold=0;
        for(int j=0;j<NB;j++) begin
            bank_we[j]=RESERVE && queued[j]!=0;
            bank_dest[j]=queued[j]; bank_data[j]=queued_data[j];
            spill[j]=0; spill_data[j]=0;
        end
        for(int j=0;j<SOURCES;j++) begin
            b=bank_t'(wb_tag[j]);
            if(wb_tag[j]!=0 && !restart && !rst) begin
                if(RESERVE && bank_we[b]) begin
                    spill[b]=wb_tag[j]; spill_data[b]=wb_data[j];
                end else begin
                    bank_we[b]=1;
                    bank_dest[b]=wb_tag[j];
                    bank_data[b]=wb_data[j];
                end
            end
        end
        for(int j=0;j<W;j++) begin
            b=bank_t'(insert[j].d);
            if(consume && fold_request[j] && !bank_we[b]) begin
                fold[j]=1; nfold=nfold+1'b1;
                bank_we[b]=1;
                bank_dest[b]=insert[j].d;
                bank_data[b]=folded_value[j];
            end
        end
    end
    for(genvar b=0;b<NB;b++) begin : pending_write
        always_ff @(posedge clk) begin
            queued[b]<=rst ? 0 : spill[b];
            queued_data[b]<=spill_data[b];
        end
    end
    always_ff @(posedge clk) begin
        if(rst) begin
            ready<=P'(32'hffffffff);
        end else if(!restart) begin
            for(int j=0;j<W;j++) begin
                if(consume && j<count && insert[j].d!=0) ready[insert[j].d]<=fold[j];
                if(valid[j] && ex_u[j].u.ins[6:0]==7'h73) csr_src<=op_a[j];
            end
            for(int b=0;b<NB;b++) begin
                if(bank_we[b] && (!RESERVE || queued[b]==0)) ready[bank_dest[b]]<=1;
                if(spill[b]!=0) ready[spill[b]]<=1;
            end
        end
    end
    // Retirement values serve the differential checker only. This shadow
    // is absent from physical builds and never feeds back into execution.
    if(TRACE_VALUES) begin : debug_values
        word_t shadow[P];
        always_ff @(posedge clk) begin
            if(rst) begin
                for(int j=0;j<32;j++) shadow[j]<=0;
            end else begin
                for(int j=0;j<NB;j++) begin
                    if(bank_we[j]) shadow[bank_dest[j]]<=bank_data[j];
                    if(spill[j]!=0) shadow[spill[j]]<=spill_data[j];
                end
            end
        end
        for(genvar j=0;j<W;j++) begin : trace_read
            wire tag_t d=rob[j].d;
            assign values[j]=d==0 ? 0 : ext_done ? ext_result : retired[j].ins[6:0]==7'h73 ? csr_value : shadow[d];
        end
    end else begin : no_debug
        for(genvar j=0;j<W;j++) begin : tieoff
            assign values[j]=0;
        end
    end

    // No speculative operation writes architectural state. A restart
    // restores the committed map and reclaims every in-flight allocation.
    always_ff @(posedge clk) begin : state
        if(rst) begin
            head<=0; tail<=0; alloc<=0; release_ptr<=tag_t'(P-32);
            cp_head<=0; cp_tail<=0; serial_pending<=0; div_busy<=0; m_valid<=0;
            ld_head<=0; ld_tail<=0; st_head<=0; st_tail<=0;
            initialized<=0;
            for(int j=0;j<32;j++) begin
                rat[j]<=tag_t'(j); committed[j]<=tag_t'(j);
            end
        end else if(restart) begin
            head<=0; tail<=0; alloc<=release_ptr-tag_t'(P-32);
            cp_head<=0; cp_tail<=0; serial_pending<=0; div_busy<=0; m_valid<=0;
            ld_head<=0; ld_tail<=0; st_head<=0; st_tail<=0;
            for(int j=0;j<32;j++) rat[j]<=committed[j];
        end else begin
            head<=head+seq_t'(commits);
            release_ptr<=release_ptr+tag_t'(freed);
            ld_head<=ld_head+seq_t'(ret_load);
            st_head<=st_head+seq_t'(ret_store);
            for(int j=0;j<W;j++) begin
                if(j<commits && rob[j].d!=0) begin
                    committed[retired[j].ins[11:7]]<=rob[j].d;
                end
                if(j<freed) begin
                    free_list[release_ptr+tag_t'(j)]<=recycle[j];
                    initialized[release_ptr+tag_t'(j)]<=1;
                end
            end
            if(serial(current.ins) && commits!=0) serial_pending<=0;
            if(branch_issue) cp_head<=cp_head+1'b1;
            if(missed) begin
                cp_tail<=cp_head+1'b1;
                serial_pending<=0;
                alloc<=checkpoint[cp_head[2:0]].alloc;
                ld_tail<=checkpoint[cp_head[2:0]].loads;
                st_tail<=checkpoint[cp_head[2:0]].stores;
                tail<=head+br_age+1'b1;
                for(int j=0;j<32;j++) rat[j]<=snapshot[cp_head[2:0]][j];
            end else if(consume) begin
                if(exchange) begin
                    initialized[alloc+tag_t'(victim)]<=1;
                    initialized[alloc+tag_t'(writes)]<=1;
                    free_list[alloc+tag_t'(victim)]<=spare;
                    free_list[alloc+tag_t'(writes)]<=candidates[victim[$clog2(W)-1:0]];
                end
                serial_pending<=new_serial;
                tail<=tail+seq_t'(count);
                alloc<=alloc+tag_t'(writes);
                ld_tail<=ld_tail+seq_t'(new_load);
                st_tail<=st_tail+seq_t'(new_store);
                for(int j=0;j<32;j++) rat[j]<=renamed[j];
                if(new_branch) begin
                    cp_tail<=cp_tail+1'b1;
                    checkpoint[cp_tail[2:0]]<='{alloc+tag_t'(writes),ld_tail+seq_t'(new_load),st_tail+seq_t'(new_store)};
                    for(int j=0;j<32;j++) snapshot[cp_tail[2:0]][j]<=renamed[j];
                end
            end
            if(div_issue) begin div_busy<=1; dividing<=div_slot; end
            if(div_write) div_busy<=0;
            m_valid<=m_issue;
            for(int j=0;j<MUL;j++) multiplying[j]<=mul_slot[j];
        end
    end

    // The rest of the ROB stores immutable rename records. W consecutive
    // slots never share a bank, including at wrap and for six-wide builds.
    localparam int RB=$clog2(W), BANKS=1<<RB;
    typedef logic [RB-1:0] rb_t;
    record_t dispatch[W],prefetched[BANKS];
    wire rid_t boundary=h+rid_t'(IQ);
    for(genvar j=0;j<W;j++) assign dispatch[j]='{insert[j],fold[j]};
    for(genvar b=0;b<BANKS;b++) begin : backing
        record_t rows[R/BANKS];
        wire rb_t src=rb_t'(b)-rb_t'(tail);
        wire rid_t wp=rid_t'(tail)+rid_t'(src);
        wire rid_t rp=boundary+rid_t'(rb_t'(rb_t'(b)-rb_t'(boundary)));
        assign prefetched[b]=rows[rp[B-1:RB]];
        always_ff @(posedge clk) if(consume && 4'(src)<count)
            rows[wp[B-1:RB]]<=dispatch[src];
    end

    // Decode each scoreboard update once, then match it against the
    // relative window. No full-ROB completion or refill write ports.
    status_t completion[W];
    always_comb begin : finish_lane
        for(int j=0;j<W;j++) begin
            completion[j]='0;
            completion[j].fault=ex_u[j].u.fault;
            completion[j].waiting=special(ex_u[j].u.ins) || muldiv(ex_u[j].u.ins) || pipe_load(ex_u[j].u.ins);
            completion[j].done=!completion[j].waiting;
            if(control(ex_u[j].u.ins)) begin
                completion[j].resolved=target[j]; completion[j].taken=direction[j];
            end
            if(ex_u[j].u.fault==0) begin
                if(!legal[j] && !special(ex_u[j].u.ins) && ex_u[j].u.ins[6:0]!=7'h73) completion[j].fault=2;
                else if(fp_memory(ex_u[j].u.ins) && !fp_enable) completion[j].fault=2;
                else if(pipe_store(ex_u[j].u.ins)) begin
                    completion[j].address=result[j];
                    completion[j].store_data=op_b[j]<<{result[j][2:0],3'b0};
                    if(|(result[j][2:0]&((3'd1<<ex_u[j].u.ins[13:12])-1'b1)))
                        completion[j].fault=6;
                    else if(fp_memory(ex_u[j].u.ins) && (result[j]<BASE || result[j]>=LIMIT))
                        completion[j].fault=7;
                    else if(!(result[j]>=BASE && result[j]<LIMIT) &&
                            result[j]!=64'h40600004 &&
                            !(result[j]>=64'h40000000 && result[j]<64'h40000020))
                        completion[j].fault=7;
                end
            end
        end
        for(int j=0;j<LD;j++) if(l_issue[j]) begin
            completion[l_lane[j]].address=l_addr[j];
            completion[l_lane[j]].waiting=l_join[j];
            completion[l_lane[j]].done=!probe[j] || l_hit[j];
            if(ex_u[l_lane[j]].u.fault==0 && ex_u[l_lane[j]].u.ins[14:12]!=7) begin
                if(fp_memory(ex_u[l_lane[j]].u.ins))
                    completion[l_lane[j]].store_data=ex_u[l_lane[j]].u.ins[12] ?
                        l_result[j] : {32'hffffffff,l_result[j][31:0]};
                if(fp_memory(ex_u[l_lane[j]].u.ins) && !fp_enable) completion[l_lane[j]].fault=2;
                else if(l_misaligned[j]) completion[l_lane[j]].fault=4;
                else if(l_access[j]) completion[l_lane[j]].fault=5;
            end
        end
    end

    entry_t payload[IQ+W];
    status_t updated[IQ+W];
    always_comb begin : advance
        record_t r;
        rid_t id;
        for(int k=0;k<IQ+W;k++) begin
            id=h+rid_t'(k);
            r=prefetched[rb_t'(id)];
            if(k<IQ && k<used) begin
                payload[k]=rob[k];
                updated[k]=meta[k];
                for(int j=0;j<W;j++) if(valid[j] && slot[j]==id)
                    updated[k]=completion[j];
`ifdef X1_FP_OOO
                if(fp_issue && fp_slot==id) begin
                    updated[k].waiting=!fp_illegal;
                    updated[k].done=fp_illegal;
                    if(fp_illegal) updated[k].fault=2;
                end
                if(fp_return && rid_t'(fp_dest)==id) begin
                    updated[k].waiting=0;
                    updated[k].done=1;
                    updated[k].store_data=fp_value;
                    updated[k].flags=fp_status;
                end
`endif
                if(invalidate_load[k]) begin
                    updated[k].violation=1; updated[k].offender=cause_pc[k];
                end
                if(div_write && dividing==id) updated[k].done=1;
                for(int j=0;j<MUL;j++) if(m_valid[j] && multiplying[j]==id)
                    updated[k].done=1;
                if(refill && meta[k].waiting && pipe_load(rob[k].u.ins) &&
                   meta[k].address[63:6]==completed) begin
                    updated[k].waiting=0;
                    if(failure) begin updated[k].done=1; updated[k].fault=5; end
                end
            end else begin
                if(k>=used && consume && seq_t'(k)-used<seq_t'(count))
                    r=dispatch[rb_t'(seq_t'(k)-used)];
                payload[k]=r.e;
                updated[k]='0;
                updated[k].done=r.folded;
                updated[k].fault=r.e.u.fault;
            end
        end
    end
    // Inactive entries are don't-care. Head/tail and the valid masks
    // are the only state required to discard speculative work.
    for(genvar k=0;k<IQ;k++) begin : window
        entry_t instruction;
        status_t status;
        assign rob[k]=instruction;
        assign meta[k]=status;
        always_ff @(posedge clk) begin
            for(int n=0;n<=W;n++) if(commits==4'(n)) begin
                instruction<=payload[k+n];
                status<=updated[k+n];
            end
        end
    end
`ifdef X1_ASSERT
    always_ff @(posedge clk) if(!rst) begin
        assert(used<=seq_t'(R) && available<=tag_t'(P-32) && cp_tail-cp_head<=4'd8);
        assert(ld_tail-ld_head<=seq_t'(LQ) && st_tail-st_head<=seq_t'(SQ));
        if(!restart) for(int i=0;i<SOURCES;i++) if(wb_tag[i]!=0) begin
            assert(wb_tag[i]==bank_dest[bank_t'(wb_tag[i])] || wb_tag[i]==spill[bank_t'(wb_tag[i])]);
            for(int j=i+1;j<SOURCES;j++) assert(wb_tag[i]!=wb_tag[j]);
        end
        for(int i=0;i<W;i++) if(valid[i]) begin
            assert(!meta[age_t'(slot[i]-h)].done && !meta[age_t'(slot[i]-h)].waiting);
            assert(ready[ex_u[i].a] && ready[ex_u[i].b]);
        end
        assert(!early_sent || missed || restart);
        if(launch && !store) begin
            assert(!restart && !aw_sent && !w_sent);
            assert(send_id==age_t'(commits) && commits!=0);
        end
        if(aw_sent || w_sent) assert(store || ext_write);
        if(ext_busy || ext_start) begin
            assert(used==1 && serial_pending && special(rob[0].u.ins));
            assert(!launch && !store && l_issue==0 && st_issue==0);
        end
        if(ext_busy) assert(!take_irq && (!restart || ext_fault!=0));
        if(div_wait) assert(div_busy && !div_issue);
        if(consume) begin
            assert(demand==writes);
            for(int i=0;i<W;i++) if(i<writes) begin
                assert(allocation[i]!=0);
                for(int j=0;j<i;j++) assert(allocation[i]!=allocation[j]);
            end
        end
        for(int b=0;b<NB;b++) if(spill[b]!=0) begin
            assert(bank_we[b] && bank_dest[b]!=spill[b] && bank_t'(spill[b])==bank_t'(b));
        end
        assert(ready[0] && rat[0]==0 && committed[0]==0);
        assert(!restart || (commits==0 || fence_i || ret_priv));
        assert(!branch_issue || cp_tail!=cp_head);
        for(int i=0;i<32;i++) for(int j=i+1;j<32;j++) begin
            assert(committed[i]!=committed[j]);
            assert(rat[i]!=rat[j]);
        end
    end
`endif
endmodule
