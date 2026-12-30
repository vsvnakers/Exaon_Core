// X1 integer OoO core. R and P are powers of two. ROB pointers include
// a wrap bit, and physical register zero always denotes x0.
module x1_core import x1_pkg::*; #(
    parameter int W=4, R=64, P=128, IQ=32, LD=2, ST=1, MUL=1,
    parameter int LQ=24, SQ=16, M=16, INDEX=8,
    parameter bit SPECULATE=1, CLUSTER=0, PAIR_DEP=1,
    parameter bit ADVANCED=1, PREDICT=1, FOLD=1, PREFETCH=1,
    parameter word_t BASE=64'h80000000, LIMIT=64'h80400000
)(
    input logic clk,rst,irq,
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
        if(W<2 || W>8 || (CLUSTER && W%2!=0) || R<(2*W) || (R&(R-1))!=0 || IQ>R ||
           P<64 || (P&(P-1))!=0 || LD<1 || ST<1 || MUL<1 ||
           M<2 || M>128 || (M&(M-1))!=0) $fatal(1,"invalid X1 configuration");
    end

    entry_t rob[R];
    logic done[R],waiting[R],taken[R];
    logic [3:0] fault[R];
    logic violation[R];
    // A violated load learns which older store PC to wait for. Hash
    // aliases may add stalls. The address check below still catches misses.
    logic [255:0] wait_store,wait_all;
    logic [5:0] dependency[256],offender[R];
    word_t address[R],store_data[R],resolved[R];
    seq_t head,tail,ld_head,ld_tail,st_head,st_tail;
    wire [B:0] used=tail-head;
    wire [B-1:0] h=head[B-1:0];
    assign occupancy=16'(used);
    tag_t rat[32],committed[32],free_list[P];
    tag_t alloc,release_ptr;
    word_t prf[P];
    logic ready[P];
    check_t checkpoint[8];
    tag_t snapshot[8][32];
    logic [3:0] cp_head,cp_tail;
    logic serial_pending;

    // A store cannot be observed externally until every older instruction
    // is irrevocable. Hold AW and W independently until the matching B.
    wire store=used!=0 && rob[h].u.ins[6:0]==7'h23 && done[h] && fault[h]==0;
    logic aw_sent,w_sent;
    wire ram=address[h]>=BASE && address[h]<LIMIT;
    assign awvalid=store && !aw_sent && !rst;
    assign wvalid=store && !w_sent && !rst;
    assign awsize=ram ? 3 : {1'b0,rob[h].u.ins[13:12]};
    assign awaddr=ram ? {address[h][63:3],3'b0} : address[h];
    assign wdata=store_data[h];
    assign wstrb=mask(address[h],rob[h].u.ins[13:12]);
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
    wire qualified=used!=0 && done[h] && !rst;
    always_comb current=qualified ? rob[h].u : '0;
    word_t csr_value,trap_target;
    assign fault_pc=current.pc;
    x1_csr csr(.clk,.rst,.timer,.commits,.u(current),.src(prf[rob[h].a]),
        .tval(current.fault==1 || current.ins==32'h100073 ? current.pc : address[h]),
        .fault(write_error ? 4'd7 : qualified ? fault[h] : 4'd0),
        .irq,.enable_irq(qualified && !store),.take_irq,.exception,.value(csr_value),.trap_pc(trap_target));
    wire trap=take_irq || exception!=0;
    wire fence_i=qualified && current.ins[6:0]==7'h0f && current.ins[14:12]==1;
    assign replay=qualified && violation[h] && !trap;
    wire restart=replay || trap || fence_i || (qualified && current.ins==32'h30200073);
    logic [3:0] freed,ret_load,ret_store;
    tag_t recycle[W];
    decode_t train_u;
    word_t train_target;
    prediction_t train_pred;
    logic train_taken;
    always_comb begin : retire
        logic stop;
        rid_t id;
        entry_t e;
        stop=trap; commits=0; freed=0; ret_load=0; ret_store=0;
        branch=0; train_u='0; train_pred='0; train_target=0; train_taken=0;
        for(int k=0;k<W;k++) begin
            id=h+rid_t'(k); e=rob[id];
            retired[k]=e.u; addresses[k]=address[id]; recycle[k]=0;
            values[k]=e.d==0 ? 0 : e.u.ins[6:0]==7'h73 ? csr_value : prf[e.d];
            if(seq_t'(k)>=used || !done[id] || fault[id]!=0 || violation[id] || rst ||
                (serial(e.u.ins) && k!=0) || (control(e.u.ins) && branch) ||
                (e.u.ins[6:0]==7'h23 && (k!=0 || !store_ok))) stop=1;
            if(!stop) begin
                commits=commits+1'b1;
                if(e.d!=0) begin
                    recycle[freed[$clog2(W)-1:0]]=e.old;
                    freed=freed+1'b1;
                end
                if(e.u.ins[6:0]==7'h03) ret_load=ret_load+1'b1;
                if(e.u.ins[6:0]==7'h23) ret_store=ret_store+1'b1;
                if(control(e.u.ins)) begin
                    branch=1; train_u=e.u; train_pred=e.prediction;
                    train_target=resolved[id]; train_taken=taken[id];
                end
                if(serial(e.u.ins)) stop=1;
            end
        end
    end

    logic fetch,ihit,ierr,consume;
    word_t fetch_pc;
    logic [511:0] iline;
    decode_t incoming[W];
    logic [3:0] count;
    prediction_t hint,restore;
    wire redirect=restart || missed;
    x1_front #(.W(W),.RESET_PC(BASE),.ADVANCED(ADVANCED),.PREDICT(PREDICT)) front(
        .clk,.rst,.redirect,.restore,.fetch_pc,.request(fetch),.hit(ihit),.error(ierr),.line(iline),
        .bundle(incoming),.prediction(hint),.count,.consume,
        .train(branch),.actual(train_taken),.retired(train_u),.original(train_pred),.resolved(train_target));

    // Rename in program order, including intra-group RAW and WAW. The
    // free FIFO holds every uncommitted allocation until retirement moves
    // the architectural boundary. A branch need only save its read pointer.
    tag_t renamed[32];
    entry_t insert[W];
    logic [3:0] writes,new_load,new_store,nfold;
    logic new_branch,new_serial;
    logic [W-1:0] fold;
    word_t folded_value[W];
    always_comb begin : rename
        ins_t ins,prev;
        tag_t d,a;
        logic [4:0] rd;
        logic fresh;
        writes=0; new_load=0; new_store=0; new_branch=0; new_serial=0;
        fold=0; nfold=0; prev=0; fresh=0;
        for(int i=0;i<32;i++) renamed[i]=rat[i];
        for(int j=0;j<W;j++) begin
            ins=incoming[j].ins;
            rd=destination(ins);
            a=renamed[first(ins)];
            d=rd==0 ? 0 : free_list[alloc+tag_t'(writes)];
            insert[j]='{incoming[j],a,renamed[second(ins)],d,renamed[rd],hint};
            folded_value[j]=0;
            if(j<count) begin
                if(rd!=0) begin
                    // Copy only stable sources. A newly allocated tag may
                    // still contain an unrelated ready value this cycle.
                    fresh=0;
                    for(int i=0;i<j;i++) if(insert[i].d==a && a!=0) fresh=1;
                    if(FOLD && incoming[j].fault==0) begin
                        if(ins[6:0]==7'h37 || ins[6:0]==7'h17) begin
                            fold[j]=1;
                            folded_value[j]=sext32({ins[31:12],12'b0})+
                                (ins[6:0]==7'h17 ? incoming[j].pc : 0);
                        end else if(ins[6:0]==7'h13 && ins[14:12]==0) begin
                            if(!fresh && ready[a] && ins[31:20]==0) begin
                                fold[j]=1; folded_value[j]=prf[a];
                            end
                            if(j>0 && (prev[6:0]==7'h37 || prev[6:0]==7'h17) &&
                               prev[11:7]!=0 && prev[11:7]==ins[19:15]) begin
                                fold[j]=1;
                                folded_value[j]=folded_value[j-1]+{{52{ins[31]}},ins[31:20]};
                            end
                        end
                    end
                    renamed[rd]=d;
                    writes=writes+1'b1;
                end
                if(ins[6:0]==7'h03) new_load=new_load+1'b1;
                if(ins[6:0]==7'h23) new_store=new_store+1'b1;
                if(control(ins)) new_branch=1;
                if(serial(ins)) new_serial=1;
                if(fold[j]) nfold=nfold+1'b1;
            end
            prev=ins;
        end
    end
    assign folded=consume ? nfold : 0;
    wire [T-1:0] available=release_ptr-alloc;
    assign consume=!rst && !redirect && !serial_pending && count!=0 &&
        used+seq_t'(count)<=seq_t'(R) && tag_t'(writes)<=available &&
        (!new_branch || cp_tail-cp_head!=4'd8) &&
        ld_tail-ld_head+seq_t'(new_load)<=seq_t'(LQ) && st_tail-st_head+seq_t'(new_store)<=seq_t'(SQ);

    // Sliding issue window. Loads and stores retain their ROB age until
    // retirement. A stalled older ALU or divide does not block ready work.
    logic [W-1:0] valid;
    rid_t slot[W],l_slot[LD],mul_slot[MUL],div_slot;
    logic [B:0] l_age[LD];
    logic [LD-1:0] l_issue;
    logic [MUL-1:0] m_issue;
    logic div_issue,div_busy,div_done;
    logic branch_issue;
    rid_t br_slot;
    seq_t br_age;
    word_t quotient;
    localparam int GROUPS=CLUSTER ? 2 : 1;
    int st_lane[ST],st_age[ST];
    logic [ST-1:0] st_issue;
    always_comb begin : select_ready
        logic skip,older_store,older_branch,blocked;
        logic [63:0] pending_stores;
        logic is_load,is_store,is_branch,is_mul,is_div,eligible;
        int n,nl,ns,nm,group_id,lane_id;
        int next_lane[GROUPS];
        rid_t id;
        entry_t e;
        for(int c=0;c<GROUPS;c++) next_lane[c]=c;
        for(int j=0;j<ST;j++) begin st_lane[j]=0; st_age[j]=0; end
        st_issue='0;
        pending_stores=0;
        n=0; nl=0; ns=0; nm=0; older_store=0; older_branch=0;
        div_issue=0; div_slot=0; branch_issue=0; br_slot=0; br_age=0;
        valid='0; m_issue='0; l_issue='0; skip=0; reordered=0;
        for(int j=0;j<W;j++) slot[j]=0;
        for(int j=0;j<MUL;j++) mul_slot[j]=0;
        for(int j=0;j<LD;j++) begin l_age[j]=0; l_slot[j]=0; end
        for(int k=0;k<IQ;k++) begin
            id=h+rid_t'(k); e=rob[id];
            is_load=e.u.ins[6:0]==7'h03;
            is_store=e.u.ins[6:0]==7'h23;
            is_branch=control(e.u.ins);
            is_mul=muldiv(e.u.ins) && !e.u.ins[14];
            is_div=muldiv(e.u.ins) && e.u.ins[14];
            eligible=k<used && !done[id] && !waiting[id] && !restart && !rst;
            // Two age-ordered sets of issue lanes share the PRF and memory ports.
            group_id=CLUSTER ? int'(id[0]) : 0;
            lane_id=next_lane[group_id];
            blocked=!SPECULATE ? older_store : wait_store[e.u.pc[8:1]] &&
                    (PAIR_DEP && !wait_all[e.u.pc[8:1]] ?
                     pending_stores[dependency[e.u.pc[8:1]]] : older_store);
            if(eligible && lane_id<W && ready[e.a] && ready[e.b] &&
                (!serial(e.u.ins) || k==0) && (!is_load || (!blocked && nl<LD)) &&
                (!is_store || ns<ST) && (!is_branch || !older_branch) &&
                (!is_div || (!older_branch && !div_busy && !div_issue)) &&
                (!is_mul || (!older_branch && nm<MUL))) begin
                valid[lane_id]=1; slot[lane_id]=id; n++;
                next_lane[group_id]+=GROUPS;
                if(skip) reordered=1;
                if(is_branch) begin branch_issue=1; br_slot=id; br_age=seq_t'(k); end
                if(is_div) begin div_issue=1; div_slot=id; end
                if(is_mul) begin m_issue[nm]=1; mul_slot[nm]=id; nm++; end
                if(is_load) begin l_issue[nl]=1; l_slot[nl]=id; l_age[nl]=seq_t'(k); nl++; end
                if(is_store) begin st_issue[ns]=1; st_lane[ns]=lane_id; st_age[ns]=k; ns++; end
            end else if(k<used && !done[id]) skip=1;
            if(eligible && is_store) begin
                older_store=1;
                pending_stores[e.u.pc[6:1]]=1;
            end
            if(eligible && is_branch) older_branch=1;
        end
        issued=4'(n);
    end

    word_t result[W],target[W];
    logic [W-1:0] legal,direction;
    for(genvar j=0;j<W;j++) begin : execute
        wire [31:0] ins=rob[slot[j]].u.ins;
        word_t alu;
        wire jump,conditional;
        /* verilator lint_off PINCONNECTEMPTY */
        exn_lane64 lane(.insn(ins),.pc(rob[slot[j]].u.pc),
            .a(prf[rob[slot[j]].a]),.b(prf[rob[slot[j]].b]),.legal(legal[j]),
            .jump,.branch_taken(conditional),.alu,.writes(),.load(),.store(),.divide(),.div_a(),.div_b());
        /* verilator lint_on PINCONNECTEMPTY */
        assign result[j]=jump ? nextpc(rob[slot[j]].u) : alu;
        assign direction[j]=jump || conditional;
        assign target[j]=direction[j] ? {alu[63:1],1'b0} : nextpc(rob[slot[j]].u);
    end
    // Checkpoints are consumed in branch order. Older computations may
    // still be outstanding when the younger path is discarded.
    always_comb begin : recovery
        missed=0; restore=rob[br_slot].prediction;
        for(int j=0;j<W;j++) if(branch_issue && valid[j] && slot[j]==br_slot) begin
            missed=legal[j] && target[j]!=rob[br_slot].prediction.target;
            restore.target=target[j];
            if(rob[br_slot].u.ins[6:0]==7'h63)
                restore.history={rob[br_slot].prediction.history[30:0],direction[j]};
        end
        if(restart) begin
            restore='0;
            restore.target=replay ? current.pc : fence_i && !trap ? nextpc(current) : trap_target;
        end
    end

    wire [31:0] di=rob[div_slot].u.ins;
    wire [63:0] da=prf[rob[div_slot].a],db=prf[rob[div_slot].b];
    wire [63:0] dividend=di[3] ? {{32{!di[12] && da[31]}},da[31:0]} : da;
    wire [63:0] divisor=di[3] ? {{32{!di[12] && db[31]}},db[31:0]} : db;
    exn_div #(.XLEN(64)) divider(clk,rst,restart,div_issue,dividend,divisor,di[13:12],div_done,quotient);
    rid_t dividing;
    logic [MUL-1:0] m_valid;
    rid_t multiplying[MUL];
    word_t product[MUL];
    for(genvar j=0;j<MUL;j++) begin : multipliers
        wire [2:0] f=rob[mul_slot[j]].u.ins[14:12];
        wire [63:0] a=prf[rob[mul_slot[j]].a],b=prf[rob[mul_slot[j]].b];
        logic signed [64:0] x,y;
        wire signed [129:0] p=x*y;
        wire [31:0] i=rob[multiplying[j]].u.ins;
        assign product[j]=i[3] ? sext32(p[31:0]) : i[14:12]==0 ? p[63:0] : p[127:64];
        always_ff @(posedge clk) if(m_issue[j]) begin
            x<={(f==1 || f==2) && a[63],a}; y<={f==1 && b[63],b};
        end
    end

    word_t l_addr[LD],l_data[LD],merge[LD],l_result[LD];
    logic [7:0] bytes[LD];
    logic [LD-1:0] probe,l_hit,l_join,l_full,l_misaligned,l_access;
    logic refill,failure;
    logic [63:6] completed;
    // Compare only older stores. Youngest matching byte wins. When the
    // queue covers part of a load, merge the rest from the cache.
    for(genvar j=0;j<LD;j++) begin : loads
        wire [31:0] i=rob[l_slot[j]].u.ins;
        assign l_addr[j]=prf[rob[l_slot[j]].a]+{{52{i[31]}},i[31:20]};
        wire [7:0] need=mask(l_addr[j],i[13:12]);
        assign l_misaligned[j]=|(l_addr[j][2:0] & ((3'd1<<i[13:12])-1'b1));
        assign l_access[j]=l_addr[j]<BASE || l_addr[j]>=LIMIT;
        always_comb begin : forwarding
            rid_t id;
            logic [7:0] strobe;
            merge[j]=0; bytes[j]=0; strobe=0;
            for(int k=0;k<IQ;k++) begin
                id=h+rid_t'(k);
                if(k<l_age[j] && done[id] && rob[id].u.ins[6:0]==7'h23 &&
                   address[id][63:3]==l_addr[j][63:3]) begin
                    strobe=mask(address[id],rob[id].u.ins[13:12]);
                    bytes[j]=bytes[j] | strobe;
                    for(int b=0;b<8;b++) if(strobe[b]) merge[j][b*8+:8]=store_data[id][b*8+:8];
                end
            end
        end
        word_t merged;
        for(genvar b=0;b<8;b++) begin : byte_select
            assign merged[b*8+:8]=bytes[j][b] ? merge[j][b*8+:8] : l_data[j][b*8+:8];
        end
        assign l_full[j]=(bytes[j]&need)==need;
        assign l_result[j]=extend(merged,l_addr[j][2:0],i[14:12]);
        assign probe[j]=l_issue[j] && !l_full[j] && !l_misaligned[j] && !l_access[j] &&
                        i[14:12]!=7 && rob[l_slot[j]].u.fault==0;
    end
    assign forwarded=|(l_issue & l_full);
    x1_cache #(.LD(LD),.M(M),.INDEX(INDEX),.PREFETCH(PREFETCH),.BASE(BASE),.LIMIT(LIMIT)) cache(
        .clk,.rst,.invalidate(fence_i),.fetch,.fetch_pc,.ihit,.ierror(ierr),.instruction(iline),
        .load(probe),.addr(l_addr),.data(l_data),.hit(l_hit),.joined(l_join),
        .refill,.failure,.completed,.store_ok,.store_addr(awaddr),.store_value(wdata),.strb(wstrb),
        .arready,.arvalid,.araddr,.rvalid,.rready,.rdata,.rid,.rlast,.rresp,.conflict,.outstanding);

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
            id=h+rid_t'(k); la=address[id];
            completed_load=done[id];
            for(int j=0;j<LD;j++) if(l_issue[j] && l_slot[j]==id && (!probe[j] || l_hit[j])) begin
                la=l_addr[j]; completed_load=1;
            end
            for(int j=0;j<ST;j++) begin
                sa=result[st_lane[j]];
                if(SPECULATE && st_issue[j] && k>st_age[j] && k<used && completed_load &&
                   rob[id].u.ins[6:0]==7'h03 && la[63:3]==sa[63:3] &&
                   |(mask(sa,rob[slot[st_lane[j]]].u.ins[13:12]) & mask(la,rob[id].u.ins[13:12]))) begin
                    invalidate_load[k]=1;
                    cause_pc[k]=rob[slot[st_lane[j]]].u.pc[6:1];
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
            dependency[current.pc[8:1]]<=offender[h];
        end
    end

    // No speculative operation writes architectural state. A restart
    // restores the committed map and reclaims every in-flight allocation.
    always_ff @(posedge clk) begin : state
        if(rst) begin
            head<=0; tail<=0; alloc<=0; release_ptr<=tag_t'(P-32);
            cp_head<=0; cp_tail<=0; serial_pending<=0; div_busy<=0; m_valid<=0;
            ld_head<=0; ld_tail<=0; st_head<=0; st_tail<=0;
            for(int j=0;j<P;j++) begin
                free_list[j]<=tag_t'(j+32);
                ready[j]<=j<32;
                prf[j]<=0;
            end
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
                if(j<commits && rob[h+rid_t'(j)].d!=0) begin
                    committed[retired[j].ins[11:7]]<=rob[h+rid_t'(j)].d;
                    if(retired[j].ins[6:0]==7'h73) begin
                        prf[rob[h].d]<=csr_value; ready[rob[h].d]<=1;
                    end
                end
                if(j<freed) free_list[release_ptr+tag_t'(j)]<=recycle[j];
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
                for(int j=0;j<W;j++) if(j<count) begin
                    rob[tail[B-1:0]+rid_t'(j)]<=insert[j];
                    violation[tail[B-1:0]+rid_t'(j)]<=0;
                    done[tail[B-1:0]+rid_t'(j)]<=fold[j];
                    waiting[tail[B-1:0]+rid_t'(j)]<=0;
                    fault[tail[B-1:0]+rid_t'(j)]<=insert[j].u.fault;
                    address[tail[B-1:0]+rid_t'(j)]<=0;
                    if(insert[j].d!=0) begin
                        ready[insert[j].d]<=fold[j];
                        if(fold[j]) prf[insert[j].d]<=folded_value[j];
                    end
                end
            end
            for(int j=0;j<W;j++) if(valid[j]) begin
                if(!muldiv(rob[slot[j]].u.ins) && rob[slot[j]].u.ins[6:0]!=7'h03) begin
                    done[slot[j]]<=1;
                    if(rob[slot[j]].u.fault==0) begin
                        if(!legal[j] && rob[slot[j]].u.ins[6:0]!=7'h73) fault[slot[j]]<=2;
                        else if(rob[slot[j]].u.ins[6:0]==7'h23) begin
                            address[slot[j]]<=result[j];
                            store_data[slot[j]]<=prf[rob[slot[j]].b]<<{result[j][2:0],3'b0};
                            if(|(result[j][2:0]&((3'd1<<rob[slot[j]].u.ins[13:12])-1'b1)))
                                fault[slot[j]]<=6;
                            else if(!(result[j]>=BASE && result[j]<LIMIT) &&
                                    result[j]!=64'h40600004 &&
                                    !(result[j]>=64'h40000000 && result[j]<64'h40000020))
                                fault[slot[j]]<=7;
                        end
                    end
                    if(rob[slot[j]].d!=0 && rob[slot[j]].u.ins[6:0]!=7'h73) begin
                        prf[rob[slot[j]].d]<=result[j]; ready[rob[slot[j]].d]<=1;
                    end
                    resolved[slot[j]]<=target[j]; taken[slot[j]]<=direction[j];
                end else begin
                    if(!legal[j] && rob[slot[j]].u.fault==0) fault[slot[j]]<=2;
                    waiting[slot[j]]<=1;
                end
            end
            for(int k=0;k<IQ;k++) if(invalidate_load[k]) begin
                violation[h+rid_t'(k)]<=1;
                offender[h+rid_t'(k)]<=cause_pc[k];
            end
            if(div_issue) begin div_busy<=1; dividing<=div_slot; end
            if(div_done) begin
                div_busy<=0; done[dividing]<=1;
                if(rob[dividing].d!=0) begin
                    prf[rob[dividing].d]<=rob[dividing].u.ins[3] ? sext32(quotient[31:0]) : quotient;
                    ready[rob[dividing].d]<=1;
                end
            end
            m_valid<=m_issue;
            for(int j=0;j<MUL;j++) begin
                multiplying[j]<=mul_slot[j];
                if(m_valid[j]) begin
                    done[multiplying[j]]<=1;
                    if(rob[multiplying[j]].d!=0) begin
                        prf[rob[multiplying[j]].d]<=product[j];
                        ready[rob[multiplying[j]].d]<=1;
                    end
                end
            end
            if(refill) for(int j=0;j<IQ;j++) begin
                if(j<used && waiting[h+rid_t'(j)] && rob[h+rid_t'(j)].u.ins[6:0]==7'h03 &&
                    address[h+rid_t'(j)][63:6]==completed) begin
                    waiting[h+rid_t'(j)]<=0;
                    if(failure) begin
                        done[h+rid_t'(j)]<=1;
                        fault[h+rid_t'(j)]<=5;
                    end
                end
            end
            for(int j=0;j<LD;j++) if(l_issue[j]) begin
                address[l_slot[j]]<=l_addr[j];
                waiting[l_slot[j]]<=l_join[j];
                if(!probe[j] || l_hit[j]) begin
                    done[l_slot[j]]<=1;
                    if(rob[l_slot[j]].u.fault==0 && rob[l_slot[j]].u.ins[14:12]!=7) begin
                        if(l_misaligned[j]) fault[l_slot[j]]<=4;
                        else if(l_access[j]) fault[l_slot[j]]<=5;
                    end
                    if(rob[l_slot[j]].d!=0) begin
                        prf[rob[l_slot[j]].d]<=l_result[j]; ready[rob[l_slot[j]].d]<=1;
                    end
                end
            end
        end
    end
`ifdef X1_ASSERT
    always_ff @(posedge clk) if(!rst) begin
        assert(used<=seq_t'(R) && available<=tag_t'(P-32) && cp_tail-cp_head<=4'd8);
        assert(ld_tail-ld_head<=seq_t'(LQ) && st_tail-st_head<=seq_t'(SQ));
        assert(prf[0]==0 && ready[0] && rat[0]==0 && committed[0]==0);
        assert(!restart || (commits==0 || fence_i || current.ins==32'h30200073));
        assert(!branch_issue || cp_tail!=cp_head);
        for(int i=0;i<32;i++) for(int j=i+1;j<32;j++) begin
            assert(committed[i]!=committed[j]);
            assert(rat[i]!=rat[j]);
        end
    end
`endif
endmodule
