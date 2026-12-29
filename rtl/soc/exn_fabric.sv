// CPU, DMA, GPU and NPU to one downstream AXI4 memory port.
// One read slot per client, four more for low priority CPU prefetch.
// No write interleaving. B may return after the next client starts AW/W.
module exn_fabric import exn_bus_pkg::*; #(
    parameter int L2_BITS=12, SLC_BITS=14,
    parameter bit PREFETCH=1, SLC_TWO_WAY=0
)(
    input logic clk, rst, boost,
    input req_t s[4], output rsp_t p[4],
    output req_t m, input rsp_t q,
    output stats_t stats[4],
    output logic [31:0] l2_hits, slc_hits, prefetched
);
    // CPU can win one bonus turn between round-robin grants. A stalled
    // address holds its grant, including when a higher priority port wakes.
    function automatic logic [1:0] pick(input logic [3:0] req,
        input logic [1:0] start, input logic bonus);
        logic [1:0] sel;
        sel=start;
        for (int i=3;i>=0;i--)
            if (req[start+i[1:0]]) sel=start+i[1:0];
        return (bonus && req[0]) ? 0 : sel;
    endfunction
    logic [3:0] want_w,wbusy,wlarge,want_r;
    logic [27:0] wline[4];
    logic [1:0] wp,rp,wh,wi,ri;
    logic wlock,aw_done,w_done,wbias,rbias,rlock,looking;
    wire held=rlock || looking;
    logic [2:0] rh,slot;
    logic [7:0] busy,usable,poison;
    logic [3:0] replay;
    logic [27:0] lines[8];
    logic [127:0] buffer_data[8];
    logic [1:0] beat[8];
    logic [3:0] original_id[4];
    logic [31:0] age[4];
    logic [27:0] prev,stride,next_line;
    logic pf_valid,trained;
    addr_t ar,locked_ar;
    for (genvar i=0;i<4;i++) begin
        assign want_w[i]=s[i].awvalid && !wbusy[i];
        assign want_r[i]=s[i].arvalid && !busy[i];
    end
    assign wi=wlock ? wh : pick(want_w,wp,boost && wbias);
    wire writing=wlock || |want_w;
    wire accept_aw=writing && !aw_done && q.awready;
    wire accept_last=writing && !w_done && s[wi].wvalid && q.wready && s[wi].wlast;
    wire [27:0] evict=s[wi].aw.addr[31:4];
    wire large_write=s[wi].aw.len!=0 &&
          !(s[wi].aw.len==3 && s[wi].aw.addr[3:0]==0 && s[wi].aw.size==2);
    wire invalidate_all=accept_aw && large_write;

    assign ri=pick(want_r,rp,boost && rbias);
    wire [3:0] available=~busy[7:4];
    wire pf_try=PREFETCH && (L2_BITS>0 || SLC_BITS>0) && pf_valid && !(|want_r) && |available;
    assign slot=held ? rh : pf_try ? {1'b1,pick(available,0,0)} : {1'b0,ri};
    wire request=held || |want_r || pf_try;
    wire cpu_path=slot==0 || slot[2];
    always_comb begin
        ar=s[ri].ar;
        if (pf_try) begin
            ar.addr={next_line,4'b0}; ar.size=2; ar.len=3; ar.id=0;
        end
        ar.id[6:4]=slot;
        if (held) ar=locked_ar;
    end
    wire [27:0] lookup=ar.addr[31:4];
    wire eligible=ar.size==2 && ar.len==3 && ar.addr[3:0]==0 &&
                  ar.addr[31:26]==6'b100000;
    // Lock the selected AXI address for a synchronous tag/data lookup.
    // A downstream stall then holds the miss without rechecking its tag.
    wire inspect=request && !held && eligible &&
                 (SLC_BITS>0 || (L2_BITS>0 && cpu_path));
    logic hazard,duplicate;
    always_comb begin
        hazard=accept_aw && (large_write || evict==lookup);
        duplicate=0;
        for (int i=0;i<4;i++)
            if (wbusy[i] && (wlarge[i] || wline[i]==lookup)) hazard=1;
        for (int i=0;i<8;i++)
            if (busy[i] && lines[i]==lookup) duplicate=1;
    end
    wire [2:0] ret=q.rid[6:4];
    wire [1:0] bid=q.bid[5:4];
    wire consume=q.rvalid && m.rready;
    wire [27:0] fill=lines[ret];
    wire install=consume && q.rlast && beat[ret]==3 && usable[ret] &&
        !poison[ret] && q.rresp==0 && !(accept_aw && evict==fill);
    wire [127:0] payload={q.rdata,buffer_data[ret][95:0]};
    logic l2_hit,l3_hit;
    logic [127:0] l2_data,l3_data;
    if (L2_BITS>0) begin : private_l2
        exn_line_store #(.INDEX(L2_BITS)) cache (
            .clk,.rst,.inspect,.lookup,.fill,.evict,.payload,.invalidate(accept_aw),.invalidate_all,
            .install(install && (ret==0 || ret[2])),.hit(l2_hit),.data(l2_data));
    end else begin
        assign l2_hit=0; assign l2_data=0;
    end
    if (SLC_BITS>0) begin : shared_l3
        exn_line_store #(.INDEX(SLC_BITS),.TWO_WAY(SLC_TWO_WAY)) cache (
            .clk,.rst,.inspect,.lookup,.fill,.evict,.payload,.invalidate(accept_aw),.invalidate_all,
            .install,.hit(l3_hit),.data(l3_data));
    end else begin
        assign l3_hit=0; assign l3_data=0;
    end
    wire use_l2=cpu_path && l2_hit;
    wire hit=looking && eligible && !hazard && (use_l2 || l3_hit);
    wire skip_pf=slot[2] && looking && (duplicate || hazard || hit);
    wire issue=request && !inspect && !skip_pf && (hit || q.arready);
    wire [27:0] delta=lookup-prev;
    wire [27:0] ahead=lookup+delta;
    // Responses are demultiplexed by the prefix. Hits replay independently
    // while other slots accept interleaved memory beats under backpressure.
    always_comb begin
        m='0;
        m.ar=ar;
        m.arvalid=request && !inspect && !hit && !skip_pf;
        m.rready=busy[ret] && (ret[2] || s[ret[1:0]].rready);
        m.aw=s[wi].aw; m.aw.id[6:4]={1'b0,wi};
        m.awvalid=writing && !aw_done;
        m.wvalid=writing && !w_done && s[wi].wvalid;
        m.wdata=s[wi].wdata; m.wstrb=s[wi].wstrb; m.wlast=s[wi].wlast;
        m.bready=wbusy[bid] && s[bid].bready;
        for (int i=0;i<4;i++) begin
            p[i]='0;
            p[i].arready=issue && slot==i[2:0];
            p[i].awready=accept_aw && wi==i[1:0];
            p[i].wready=writing && wi==i[1:0] && !w_done && q.wready;
            p[i].bvalid=q.bvalid && wbusy[i] && bid==i[1:0];
            p[i].bid={3'b0,q.bid[3:0]}; p[i].bresp=q.bresp;
            p[i].rvalid=replay[i] || (busy[i] && q.rvalid && ret==i[2:0]);
            p[i].rdata=replay[i] ? buffer_data[i][32*beat[i]+:32] : q.rdata;
            p[i].rlast=replay[i] ? beat[i]==3 : q.rlast;
            p[i].rid={3'b0,original_id[i]};
            p[i].rresp=replay[i] ? 0 : q.rresp;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            busy<=0; poison<=0; replay<=0; wbusy<=0;
            wlock<=0; aw_done<=0; w_done<=0; rlock<=0; looking<=0;
            wp<=0; rp<=0; wbias<=0; rbias<=0;
            pf_valid<=0; trained<=0; prev<=0; stride<=0;
            l2_hits<=0; slc_hits<=0; prefetched<=0;
            for (int i=0;i<4;i++) stats[i]<='0;
        end else begin
            if (writing) begin
                wh<=wi; wlock<=1;
                if (accept_aw) begin
                    aw_done<=1; wbusy[wi]<=1; wline[wi]<=evict; wlarge[wi]<=large_write;
                    for (int i=0;i<8;i++)
                        if (large_write || evict==lines[i]) poison[i]<=1;
                end
                if (accept_last) w_done<=1;
                if ((aw_done || accept_aw) && (w_done || accept_last)) begin
                    wlock<=0; aw_done<=0; w_done<=0;
                    if (!(boost && wbias && wi==0)) wp<=wi+1'b1;
                    wbias<=wi!=0;
                end
            end
            if (q.bvalid && m.bready) wbusy[bid]<=0;
            looking<=inspect;
            if (inspect) begin rh<=slot; locked_ar<=ar; end
            if (m.arvalid && !q.arready) begin
                rlock<=1; rh<=slot; locked_ar<=ar;
            end
            if (skip_pf) pf_valid<=0;
            if (issue) begin
                rlock<=0; busy[slot]<=1; beat[slot]<=0;
                lines[slot]<=lookup; usable[slot]<=eligible;
                poison[slot]<=hazard;
                if (slot[2]) begin
                    prefetched<=prefetched+1; pf_valid<=0;
                end else begin
                    if (!(boost && rbias && slot==0)) rp<=slot[1:0]+1'b1;
                    rbias<=slot!=0;
                    original_id[slot[1:0]]<=ar.id[3:0];
                    if (hit) begin
                        replay[slot[1:0]]<=1;
                        buffer_data[slot]<=use_l2 ? l2_data : l3_data;
                        if (use_l2) l2_hits<=l2_hits+1;
                        else slc_hits<=slc_hits+1;
                    end
                    if (slot==0 && eligible && PREFETCH) begin
                        // Two matching deltas, never speculate across a page.
                        pf_valid<=trained && delta==stride && delta!=0 && ahead[27:8]==lookup[27:8];
                        next_line<=ahead; trained<=1; stride<=delta; prev<=lookup;
                    end
                end
            end
            if (consume) begin
                if (q.rresp!=0) poison[ret]<=1;
                buffer_data[ret][32*beat[ret]+:32]<=q.rdata;
                beat[ret]<=beat[ret]+1'b1;
                if (q.rlast) busy[ret]<=0;
            end
            for (int i=0;i<4;i++) begin
                if (replay[i] && s[i].rready) begin
                    beat[i]<=beat[i]+1'b1;
                    if (beat[i]==3) begin replay[i]<=0; busy[i]<=0; end
                end
                if (p[i].arready) begin
                    stats[i].reads<=stats[i].reads+1; age[i]<=1;
                end else if (busy[i]) age[i]<=age[i]+1;
                if (p[i].awready) stats[i].writes<=stats[i].writes+1;
                if (p[i].rvalid && s[i].rready) begin
                    stats[i].rbeats<=stats[i].rbeats+1;
                    if (p[i].rlast) stats[i].latency<=stats[i].latency+age[i];
                end
                if (p[i].wready && s[i].wvalid) stats[i].wbeats<=stats[i].wbeats+1;
                if ((s[i].arvalid && !p[i].arready) || (s[i].awvalid && !p[i].awready))
                    stats[i].stalls<=stats[i].stalls+1;
            end
        end
    end
endmodule
