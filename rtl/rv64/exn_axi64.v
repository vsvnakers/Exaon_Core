// Single-hart RV64 top. AXI4 single-beat master, 64-bit little-endian beats.
// The fabric must serialize external writers against atomic sequences.
module exn_axi64 #(parameter [63:0] RESET_PC=64'h1000)(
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
    wire fetch,dr,flush,shoot,invalidate;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [63:0] da,dw,status,satp;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [7:0] ds;
    wire [1:0] size;
    wire [5:0] atom;
    localparam IDLE=0, XLATE=1, WALK=2, PTE=3, LOOKUP=4, READ=5,
               RESP=6, EXEC=7, WRITE=8, ACK=9, DONE=10;
    reg [3:0] state;
    reg privileged,is_data,write_req,failed,killed,split,access_error;
    reg [63:0] va,pa,beat,answer,store_data;
    reg [7:0] strobes;
    reg [15:0] low;
    reg [1:0] level;
    wire done=state==DONE;
    wire [1:0] mode=is_data && priv==3 && status[17] ? status[12:11] : priv;
    wire translate=mode!=3 && satp[63:60]==8;
    wire [63:0] window=beat >> {va[2:0],3'b0};
    /* verilator lint_off PINCONNECTEMPTY */
    exn_core64 #(.RESET_PC(RESET_PC),.PRIV(1)) cpu(
        .clk(clk),.rst(rst),.pc(pc),.fetch_valid(fetch),.fetch_ready(done && !is_data && !killed),
        .fetch_fault(failed),.fetch_access(access_error),.fetch_split(split),.fetch_data(answer),.pair_ok(!split && pc[2:0]==0),
        .data_valid(dr),.data_addr(da),.data_wdata(dw),.data_wstrb(ds),.data_size(size),
        .data_ready(done && is_data),.data_fault(failed),.data_access(access_error),.data_rdata(answer),.atomic_op(atom),
        .satp(satp),.status(status),.priv(priv),.flush(flush),.translation_flush(shoot),.invalidate(invalidate),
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

    // Unified 4 KiB direct-mapped, write-through cache. Bypass MMIO.
    reg [511:0] present;
    // Page offset is invariant under translation. Read all banks in
    // XLATE so the physical tag and the data are available in LOOKUP.
    wire [63:0] words;
    wire [51:0] tag;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [11:0] pad;
    /* verilator lint_on UNUSEDSIGNAL */
    wire ram=pa>=64'h80000000;
    wire fill=state==RESP && rvalid && !(|rresp) && rlast && !rid && ram;
    wire bank_en=state==XLATE || fill;
    exn_sram_bank #(9,32) data_lo(clk,bank_en,fill,va[11:3],rdata[31:0],words[31:0]);
    exn_sram_bank #(9,32) data_hi(clk,bank_en,fill,va[11:3],rdata[63:32],words[63:32]);
    exn_sram_bank #(9,32) tag_lo(clk,bank_en,fill,va[11:3],pa[43:12],tag[31:0]);
    exn_sram_bank #(9,32) tag_hi(clk,bank_en,fill,va[11:3],{12'b0,pa[63:44]},{pad,tag[51:32]});
    wire [8:0] ci=pa[11:3];

    wire cached=ram && present[ci] && tag==pa[63:12];
    reg reserved,reserved_word;
    reg [63:0] reservation;
    reg sent_aw,sent_w;
    // One transaction at a time, fixed ID zero. Narrow MMIO keeps
    // byte addresses and sizes so adjacent registers have no side effects.
    assign arlen=0;
    assign awlen=0;
    assign arid=0;
    assign awid=0;
    assign arlock=0;
    assign awlock=0;
    assign arqos=0;
    assign awqos=0;
    assign arcache=0;
    assign awcache=0;
    assign arburst=1;
    assign awburst=1;
    assign wlast=1;
    wire narrow=is_data && !ram && state!=WALK;
    assign arsize=narrow ? {1'b0,size} : 3'd3;
    assign awsize=ram ? 3'd3 : {1'b0,size};
    assign arprot={state!=WALK && !is_data,1'b0,state==WALK || privileged};
    assign awprot={2'b0,privileged};
    assign araddr=state==WALK || narrow ? pa : {pa[63:3],3'b0};
    assign arvalid=state==WALK || state==READ;
    assign rready=state==PTE || state==RESP;
    assign awaddr=ram ? {pa[63:3],3'b0} : pa;
    assign awvalid=state==WRITE && !sent_aw;
    assign wvalid=state==WRITE && !sent_w;
    assign wdata=store_data;
    assign wstrb=strobes;
    assign bready=state==ACK;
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
            state<=IDLE; present<=0; tv<=0; reserved<=0; killed<=0;
            failed<=0; is_data<=0; split<=0;
        end else begin
            case(state)
                IDLE: if(dr || fetch) begin
                    va<=dr ? da : pc;
                    is_data<=dr;
                    privileged<=dr && priv==3 && status[17] ? status[12:11]!=0 : priv!=0;
                    write_req<=dr && (|ds || (atom[5] && atom[4:0]!=2));
                    split<=0; failed<=0; access_error<=0; killed<=0;
                    state<=XLATE;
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
                WALK: if(arready) state<=PTE;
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
                    if((is_data && atom[5] && !ram) || (!is_data && !ram && pa[63:12]!=1)) begin reject; access_error<=1; end
                    else if(write_req && (!atom[5] || atom[4:0]==3)) begin
                        reserved<=0;
                        if(atom[5] && (!reserved || reservation!=pa || reserved_word!=word_access)) begin
                            answer<=64'd1<<{pa[2:0],3'b0}; state<=DONE;
                        end else begin
                            answer<=0; state<=WRITE; sent_aw<=0; sent_w<=0;
                            store_data<=dw;
                            strobes<=atom[5] ? (word_access ? 8'h0f<<pa[2:0] : 8'hff) : ds;
                        end
                    end else if(cached) begin beat<=words; state<=EXEC; end
                    else state<=READ;
                end
                READ: if(arready) state<=RESP;
                RESP: if(rvalid) begin
                    if(|rresp || rid || !rlast) begin reject; access_error<=1; end
                    else begin
                        beat<=rdata; state<=EXEC;
                        if(ram) begin
                            present[ci]<=1;
                        end
                    end
                end
                EXEC: begin
                    state<=DONE;
                    if(!is_data) begin
                        if(split) answer<={32'b0,beat[15:0],low};
                        else if(va[2:0]==6 && window[1:0]==3) begin
                            split<=1; low<=window[15:0]; va<=va+2; state<=XLATE;
                        end else answer<=window;
                    end else begin
                        answer<=beat;
                        if(atom[5] && atom[4:0]==2) begin reserved<=1; reservation<=pa; reserved_word<=word_access; end
                        else if(atom[5]) begin
                            reserved<=0; sent_aw<=0; sent_w<=0; state<=WRITE;
                            store_data<=update<<{pa[2:0],3'b0};
                            strobes<=word_access ? 8'h0f<<pa[2:0] : 8'hff;
                        end
                    end
                end
                WRITE: begin
                    if(awready) sent_aw<=1;
                    if(wready) sent_w<=1;
                    if((sent_aw || awready) && (sent_w || wready)) state<=ACK;
                end
                ACK: if(bvalid) begin
                    // An AMO miss filled this index after the synchronous tag read.
                    if(ram) present[ci]<=0;
                    if(|bresp || bid) begin reject; access_error<=1; end
                    else state<=DONE;
                end
                default: state<=IDLE;
            endcase
            if(flush && !is_data) killed<=1;
            if(invalidate) present<=0;
            if(shoot || (state==PTE && killed)) tv<=0;
        end
    end
endmodule
