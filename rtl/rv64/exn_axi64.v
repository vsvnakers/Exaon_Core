// Single-hart RV64 top. AXI4 master with critical-word-first line reads, 64-bit little-endian beats.
// The fabric must serialize external writers against atomic sequences.
module exn_axi64 #(parameter [63:0] RESET_PC=64'h1000, parameter PREDICT=1, PREFETCH=1, L1_BITS=11, LOAD_BYPASS=0)(
    input clk,rst,
    output [63:0] araddr,awaddr,wdata,
    output [7:0] wstrb,
    output arvalid,rready,awvalid,wvalid,bready,
    input arready,rvalid,awready,wready,bvalid,
    output [7:0] arlen,awlen,
    output [2:0] arsize,awsize,arprot,awprot,
    output [1:0] arburst,awburst,
    output wlast,arid,awid,arlock,awlock,
    output [3:0] arcache,awcache,arqos,awqos,
    input rlast,rid,bid,
    input [1:0] rresp,bresp,
    input [63:0] rdata,timer,
    input mtip,msip,meip,seip,
    output [63:0] pc,
    output retire,dual,user_retire,
    output [1:0] priv
);
    wire fetch,dr,redirect,shoot,invalidate,hint;
    wire [20:3] predicted;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [63:0] da,status,satp,guess;
    wire [63:0] dw /* verilator public_flat_rd */;
    /* verilator lint_on UNUSEDSIGNAL */
    wire load_hint,fast_load;
    wire store_push /* verilator public_flat_rd */;
    wire store_done /* verilator public_flat_rd */;
    wire store_error /* verilator public_flat_rd */;
    wire [63:0] sb_pc,sb_addr,sb_data,store_pc,forwarded;
    wire [7:0] sb_strb;
    wire sb_accept,sb_commit,sb_full,sb_more,covered;
    wire [63:0] words /* verilator public_flat_rd */;
    wire [7:0] ds /* verilator public_flat_rd */;
    wire [1:0] size /* verilator public_flat_rd */;
    wire [5:0] atom;
    localparam IDLE=0, XLATE=1, WALK=2, PTE=3, LOOKUP=4, READ=5,
               RESP=6, EXEC=7, WRITE=8, ACK=9, DONE=10, ITAG=11, TAIL=12, NEXT_STORE=13;
    reg [3:0] state;
    reg privileged,is_data,write_req,failed,killed,access_error;
    reg [63:0] va,pa,beat,answer,store_data;
    reg [7:0] strobes;
    reg [1:0] level;
    reg critical,fill_way,discard;
    reg [2:0] beat_no;
    wire done=state==DONE || critical;
    wire ram=pa>=64'h80000000;
    wire allow,locked;
    wire i_probe=allow && state==LOOKUP && !is_data && ram && !killed;
    wire i_hit,i_selected,d_selected;
    wire [63:0] i_word;
    wire burst=ram && (!is_data || !atom[5]);
    wire [2:0] offset=pa[5:3]+beat_no;
    wire [63:3] line_addr={pa[63:6],state==TAIL ? offset : pa[5:3]};
    wire bad_beat=|rresp || rid;
    wire final_beat=state==TAIL && beat_no==7;
    wire line_fill=rvalid && !bad_beat &&
        ((state==RESP && burst && !rlast) ||
         (state==TAIL && !discard && rlast==final_beat));
    wire i_fill=line_fill && !is_data && !killed;
    wire critical_i=i_fill && state==RESP;
    wire [1:0] mode=is_data && priv==3 && status[17] ? status[12:11] : priv;
    wire translate=mode!=3 && satp[63:60]==8;
    wire [63:0] window,if_addr;
    wire [3:0] step;
    wire request,if_ready,if_fault,if_access,split,pair_ok;
    exn_fetch64 #(.PREFETCH(PREFETCH),.L1_BITS(L1_BITS)) front(
        .clk(clk),.rst(rst),.redirect(redirect),.invalidate(invalidate),.shoot(shoot),
        .hint(hint),.predicted(predicted),
        .priv(priv),.pc(pc),.consume(fetch && if_ready),.step(step),
        .ready(if_ready),.fault(if_fault),.access(if_access),.split(split),.pair_ok(pair_ok),
        .window(window),.request(request),.address(if_addr),
        .complete(critical_i || (done && !is_data && !killed)),.failed(failed),.bus_error(access_error),
        .physical(pa[63:3]),.refill(critical_i ? rdata : answer),
        .probe(i_probe),.fill(i_fill),.last(final_beat),.way(fill_way),
        .line_addr(line_addr),.line_data(rdata),.hit(i_hit),.selected(i_selected),.cached(i_word));
    /* verilator lint_off PINCONNECTEMPTY */
    exn_pipe64 #(.RESET_PC(RESET_PC),.PRIV(1),.PREDICT(PREDICT),.LOAD_BYPASS(LOAD_BYPASS)) cpu(
        .clk(clk),.rst(rst),.pc(pc),.fetch_valid(fetch),.fetch_ready(if_ready),
        .fetch_redirect(redirect),.fetch_hint(hint),.fetch_target(predicted),.fetch_step(step),
        .fetch_fault(if_fault),.fetch_access(if_access),.fetch_split(split),.fetch_data(window),.pair_ok(pair_ok),
        .load_hint(load_hint),.load_guess(guess),
        .data_valid(dr),.data_addr(da),.data_wdata(dw),.data_wstrb(ds),.data_size(size),
        .store_pc(store_pc),.sb_pc(sb_pc),.sb_addr(sb_addr),.sb_accept(sb_accept),.sb_commit(sb_commit),
        .fast_data(words),.fast_load(fast_load),.store_push(store_push),
        .store_done(store_done),.store_error(store_error),
        .data_ready((done && is_data) || fast_load || store_push),.data_fault(done && failed),.data_access(access_error),.data_rdata(answer),.atomic_op(atom),
        .page(pa[63:12]),.machine(state!=WALK && mode==3),.execute(state!=WALK && !is_data),
        .protect_write(state!=WALK && write_req),.allow(allow),.locked(locked),
        .satp(satp),.status(status),.priv(priv),.flush(),.translation_flush(shoot),.invalidate(invalidate),
        .retire(retire),.dual(dual),.user_retire(user_retire),.halted(),.cause(),.debug_a0(),
        .timer(timer),.mtip(mtip),.msip(msip),.meip(meip),.seip(seip));
    /* verilator lint_on PINCONNECTEMPTY */

    // Sv39. Cache resolved 4 KiB subpages even for superpage leaves.
    reg [15:0] tv;
    reg [26:0] vpn[0:15];
    reg [43:0] ppn[0:15];
    reg [7:0] flags[0:15];
    wire [3:0] ti=va[15:12];
    wire hit=tv[ti] && vpn[ti]==va[38:12];
    /* verilator lint_off UNUSEDSIGNAL */
    wire [7:0] perm=flags[ti];
    /* verilator lint_on UNUSEDSIGNAL */
    wire access_ok=(mode==0 ? perm[4] : !perm[4] || (is_data && status[18])) &&
        perm[6] && (!is_data ? perm[3] : write_req ? perm[2] && perm[7] :
        perm[1] || (status[19] && perm[3]));
    wire [8:0] next_vpn=level==2 ? va[29:21] : va[20:12];
    wire [43:0] leaf=level==2 ? {rdata[53:28],va[29:12]} :
                    level==1 ? {rdata[53:19],va[20:12]} : rdata[53:10];
    wire bad_leaf=(level==2 && |rdata[27:10]) || (level==1 && |rdata[18:10]);

    // A bare data request can read its SRAM in IDLE. Translated loads
    // select the physical index after the walker or TLB resolves bit 12.
    wire bare_data=(priv==3 && (!status[17] || status[12:11]==3)) && !locked;
    wire direct=state==IDLE && dr && bare_data;
    wire probe=state==XLATE && is_data && (!translate || (hit && access_ok));
    wire d_hit;
    wire cached=ram && d_hit;
    // A speculative SRAM read has no external side effects. Only a matching
    // bare RAM load may bypass LOOKUP. Misses use the normal physical probe.
    wire preview=load_hint && ((state==IDLE && (!dr || fast_load)) || state==DONE ||
                               (state==LOOKUP && fast_load));
    reg preview_valid;
    reg [63:3] preview_addr;
    always @(posedge clk) begin
        preview_valid<=preview && !rst;
        preview_addr<=guess[63:3];
    end
    wire early_hit=preview_valid && preview_addr==da[63:3] &&
                   da>=64'h80000000 && d_hit;
    reg buffered;
    wire bypass /* verilator public_flat_rd */ =buffered && covered && dr && !atom[5] && !(|ds) && da>=64'h80000000;
    wire [63:0] cached_word;
    assign words=bypass ? forwarded : cached_word;
    assign fast_load=bypass || (dr && !atom[5] && !(|ds) &&
        ((direct && early_hit) || (state==LOOKUP && allow && is_data && cached)));
    // Present AW and W together on admission. Retain each channel's
    // payload independently until handshake, then wait for a precise B.
    assign store_push=(direct || buffered) && dr && |ds && !atom[5] &&
                      da>=64'h80000000 && sb_accept && !sb_full && !store_error;
    exn_store64 stores(clk,rst,store_push,store_done,store_error,store_pc,da,dw,ds,size,
                       sb_pc,sb_addr,sb_data,sb_strb,sb_full,sb_more,covered,forwarded);
    wire first_store=direct && |ds && !atom[5] && da>=64'h80000000;
    wire next_store=state==NEXT_STORE;
    wire launch_store=first_store || next_store;
    wire read_fill=line_fill && is_data;
    wire ack=bready && bvalid;
    wire write_ok=ack && !(|bresp) && !bid;
    assign store_done=ack && buffered;
    assign store_error=store_done && !write_ok;
    reg update_line,store_probe;
    wire [63:0] merged;
    genvar k;
    generate for(k=0;k<8;k=k+1) begin : merge_bytes
        assign merged[8*k+:8]=strobes[k] ? store_data[8*k+:8] : beat[8*k+:8];
    end endgenerate
    exn_l1_64 #(.INDEX_BITS(L1_BITS)) dcache(
        .clk(clk),.clear(rst || (ack && !write_ok)),.lookup((direct && !fast_load) || probe || preview || next_store),
        .fill(read_fill || (write_ok && update_line)),
        .last(final_beat || write_ok),.way(fill_way),.selected(d_selected),
        .addr(next_store ? sb_addr[63:3] : preview ? guess[63:3] : direct ? da[63:3] : probe ? (translate ? {8'b0,ppn[ti],va[11:3]} : va[63:3]) : line_addr),
        .data(read_fill ? rdata : merged),.word(cached_word),.hit(d_hit));
    reg reserved,reserved_word;
    reg [63:0] reservation;
    reg sent_aw,sent_w;
    // One transaction at a time, fixed ID zero. Narrow MMIO keeps
    // byte addresses and sizes so adjacent registers have no side effects.
    // Eight aligned 64-bit beats never cross a page. Page-table walks,
    // ROM, MMIO and atomics retain their single-beat protocol.
    assign arlen=state==READ && burst ? 8'd7 : 8'd0;
    assign awlen=0;
    assign arid=0;
    assign awid=0;
    assign arlock=0;
    assign awlock=0;
    assign arqos=0;
    assign awqos=0;
    assign arcache=0;
    assign awcache=0;
    assign arburst=state==READ && burst ? 2'd2 : 2'd1;
    assign awburst=1;
    assign wlast=1;
    wire narrow=is_data && !ram && state!=WALK;
    assign arsize=narrow ? {1'b0,size} : 3'd3;
    assign awsize=launch_store || ram ? 3'd3 : {1'b0,size};
    assign arprot={state!=WALK && !is_data,1'b0,state==WALK || privileged};
    assign awprot={2'b0,first_store ? (priv==3 && status[17] ? status[12:11]!=0 : priv!=0) : privileged};
    assign araddr=state==WALK || narrow ? pa : {pa[63:3],3'b0};
    assign arvalid=(state==WALK && allow) || state==READ;
    assign rready=state==PTE || state==RESP || state==TAIL;
    assign awaddr=next_store ? {sb_addr[63:3],3'b0} : first_store ? {da[63:3],3'b0} : ram ? {pa[63:3],3'b0} : pa;
    assign awvalid=launch_store || (state==WRITE && !sent_aw);
    assign wvalid=launch_store || (state==WRITE && !sent_w);
    assign wdata=next_store ? sb_data : first_store ? dw : store_data;
    assign wstrb=next_store ? sb_strb : first_store ? ds : strobes;
    assign bready=state==ACK && (!buffered || sb_commit);
    wire word_access=size==2;
    wire [31:0] old_w=pa[2] ? beat[63:32] : beat[31:0];
    wire [31:0] arg_w=pa[2] ? dw[63:32] : dw[31:0];
    wire [63:0] lhs=word_access ? {{32{old_w[31]}},old_w} : beat;
    wire [63:0] rhs=word_access ? {{32{arg_w[31]}},arg_w} : dw;
    reg [63:0] update;
    always @* case(atom[4:0])
        0: update=lhs+rhs;
        4: update=lhs^rhs;
        8: update=lhs|rhs;
        12: update=lhs&rhs;
        16: update=$signed(lhs)<$signed(rhs) ? lhs : rhs;
        20: update=$signed(lhs)>$signed(rhs) ? lhs : rhs;
        24: update=lhs<rhs ? lhs : rhs;
        28: update=lhs>rhs ? lhs : rhs;
        default: update=rhs;
    endcase
    task reject;
        begin failed<=1; state<=DONE; answer<=0; end
    endtask
    always @(posedge clk) begin
        if(rst) begin
            critical<=0;
            state<=IDLE; tv<=0; reserved<=0; killed<=0;
            failed<=0; buffered<=0; is_data<=0; store_probe<=0;
        end else begin
            critical<=0;
            case(state)
                IDLE: if((dr && !fast_load) || (!dr && request && !redirect)) begin
                    va<=dr ? da : if_addr;
                    is_data<=dr;
                    privileged<=dr && priv==3 && status[17] ? status[12:11]!=0 : priv!=0;
                    write_req<=dr && (|ds || (atom[5] && atom[4:0]!=2));
                    failed<=0; access_error<=0; killed<=0;
                    // For a bare non-atomic write, overlap the tag lookup
                    // with AW/W. Hold the old beat until a successful B.
                    if(direct) begin
                        pa<=da;
                        if(|ds && !atom[5]) begin
                            state<=WRITE;
                            buffered<=store_push;
                            sent_aw<=store_push && awready; sent_w<=store_push && wready;
                            store_probe<=1; reserved<=0;
                            store_data<=dw; strobes<=ds;
                        end else state<=LOOKUP;
                    end
                    else state<=XLATE;
                end
                XLATE: begin
                    if(killed && !is_data) state<=IDLE;
                    else if(!translate) begin pa<=va; state<=LOOKUP; end
                    else if(va[63:39]!={25{va[38]}}) reject;
                    else if(hit) begin
                        if(access_ok) begin pa<={8'b0,ppn[ti],va[11:0]}; state<=LOOKUP; end
                        else reject;
                    end else begin
                        pa<={8'b0,satp[43:0],va[38:30],3'b0};
                        level<=2; state<=WALK;
                    end
                end
                WALK: if(!allow) begin reject; access_error<=1; end
                      else if(arready) state<=PTE;
                PTE: if(rvalid) begin
                    if(|rresp || rid || !rlast) begin reject; access_error<=1; end
                    else if(!rdata[0] || (!rdata[1] && rdata[2]) || |rdata[63:54]) reject;
                    else if(rdata[1] || rdata[3]) begin
                        if(bad_leaf) reject;
                        else begin
                            tv[ti]<=1; vpn[ti]<=va[38:12]; ppn[ti]<=leaf; flags[ti]<=rdata[7:0];
                            state<=XLATE;
                        end
                    end else if(level==0 || rdata[4] || |rdata[7:6]) reject;
                    else begin
                        pa<={8'b0,rdata[53:10],next_vpn,3'b0};
                        level<=level-1'b1; state<=WALK;
                    end
                end
                LOOKUP: begin
                    fill_way<=d_selected;
                    update_line<=cached;
                    if(!allow || (is_data && atom[5] && !ram) || (!is_data && !ram && pa[63:12]!=1)) begin reject; access_error<=1; end
                    else if(!is_data) state<=killed ? IDLE : ram ? ITAG : READ;
                    else if(write_req && (!atom[5] || atom[4:0]==3)) begin
                        reserved<=0;
                        if(atom[5] && (!reserved || reservation!=pa || reserved_word!=word_access)) begin
                            answer<=64'd1<<{pa[2:0],3'b0}; state<=DONE;
                        end else begin
                            answer<=0; state<=WRITE; sent_aw<=0; sent_w<=0;
                            beat<=words;
                            store_data<=dw;
                            strobes<=atom[5] ? (word_access ? 8'h0f<<pa[2:0] : 8'hff) : ds;
                        end
                    end else if(cached) begin
                        beat<=words; answer<=words;
                        state<=atom[5] ? EXEC : IDLE;
                    end
                    else state<=READ;
                end
                ITAG: begin
                    // Recheck the physical line after a page transition.
                    fill_way<=i_selected;
                    if(killed) state<=IDLE;
                    else if(i_hit) begin answer<=i_word; state<=DONE; end
                    else state<=READ;
                end
                READ: if(arready) state<=RESP;
                RESP: if(rvalid) begin
                    beat<=rdata; answer<=rdata;
                    if(burst && !rlast) begin
                        // A successful critical word is usable before the
                        // remaining beats. Drain even a killed/error burst.
                        critical<=is_data || bad_beat;
                        failed<=bad_beat; access_error<=bad_beat;
                        discard<=bad_beat; beat_no<=1; state<=TAIL;
                    end else if(bad_beat || rlast==burst) begin
                        reject; access_error<=1;
                    end else state<=is_data && atom[5] ? EXEC : DONE;
                end
                TAIL: if(rvalid) begin
                    if(bad_beat) discard<=1;
                    if(rlast || final_beat) state<=IDLE;
                    beat_no<=beat_no+1'b1;
                end
                EXEC: begin
                    if(atom[4:0]==2) begin
                        reserved<=1; reservation<=pa; reserved_word<=word_access; state<=DONE;
                    end else begin
                        reserved<=0; sent_aw<=0; sent_w<=0; state<=WRITE;
                        // A cold atomic uses a single beat and does not allocate.
                        store_data<=update<<{pa[2:0],3'b0};
                        strobes<=word_access ? 8'h0f<<pa[2:0] : 8'hff;
                    end
                end
                NEXT_STORE: begin
                    pa<=sb_addr;
                    store_data<=sb_data; strobes<=sb_strb;
                    sent_aw<=awready; sent_w<=wready;
                    state<=WRITE; store_probe<=1;
                end
                WRITE: begin
                    if(store_probe) begin
                        fill_way<=d_selected;
                        update_line<=cached;
                        beat<=cached_word;
                        store_probe<=0;
                    end
                    if(awready) sent_aw<=1;
                    if(wready) sent_w<=1;
                    if((sent_aw || awready) && (sent_w || wready)) state<=ACK;
                end
                ACK: if(ack) begin
                    buffered<=buffered && write_ok && (sb_more || store_push);
                    if(buffered) state<=write_ok && (sb_more || store_push) ? NEXT_STORE : IDLE;
                    else if(|bresp || bid) begin reject; access_error<=1; end
                    else state<=DONE;
                end
                default: state<=IDLE;
            endcase
            if(redirect && !is_data) killed<=1;
            if(shoot || (state==PTE && killed)) tv<=0;
        end
    end
endmodule
