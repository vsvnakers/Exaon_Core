// Word-aligned, non-overlapping physical copies. One buffered word.
// Commands are snapshotted on start. The CPU owns this MMIO port.
module exn_dma import exn_bus_pkg::*; (
    input logic clk, rst,
    input req_t cpu, output rsp_t cpu_rsp,
    output req_t pass_req, input rsp_t pass_rsp,
    output req_t dma, input rsp_t dma_rsp,
    input stats_t stats[4],
    input logic [31:0] l2_hits, slc_hits, prefetched,
    output logic boost, output logic done
);
    localparam logic [19:0] BASE = 20'h10010;
    typedef enum logic [2:0] {IDLE, AR, READ, WRITE, RESP} state_t;
    state_t state;
    logic [31:0] src,dst,count,data,rd;
    logic error,aw_sent,w_sent,rv,bv,have_aw;
    logic [11:0] offset;
    logic [1:0] br,rr;
    wire cfg_r = cpu.ar.addr[31:12]==BASE;
    wire cfg_w = cpu.aw.addr[31:12]==BASE;
    wire busy = state!=IDLE;
    wire [32:0] src_end = {1'b0,src}+{1'b0,count};
    wire [32:0] dst_end = {1'b0,dst}+{1'b0,count};
    wire legal = count!=0 && !(|{src[1:0],dst[1:0],count[1:0]}) &&
                 ((src>=32'h80000000 && src_end<=33'h084000000) ||
                  (src>=32'h50000000 && src_end<=33'h050010000)) &&
                 ((dst>=32'h80000000 && dst_end<=33'h084000000) ||
                  (dst>=32'h50000000 && dst_end<=33'h050010000)) &&
                 (src_end<={1'b0,dst} || dst_end<={1'b0,src});
    // CPU always uses ID 0. Hold local responses until their own handshake.
    always_comb begin
        pass_req=cpu;
        cpu_rsp=pass_rsp;
        if (cfg_r && cpu.arvalid) begin
            pass_req.arvalid=0;
            cpu_rsp.arready=!rv;
        end
        if (rv) begin
            cpu_rsp.rvalid=1; cpu_rsp.rlast=1; cpu_rsp.rdata=rd;
            cpu_rsp.rid=0; cpu_rsp.rresp=rr;
            pass_req.rready=0;
        end
        if (cfg_w && cpu.awvalid) begin
            pass_req.awvalid=0; pass_req.wvalid=0;
            cpu_rsp.awready=!have_aw && !bv; cpu_rsp.wready=0;
        end
        if (have_aw) begin
            pass_req.wvalid=0;
            cpu_rsp.wready=1;
        end
        if (bv) begin
            pass_req.bready=0;
            cpu_rsp.bvalid=1; cpu_rsp.bid=0; cpu_rsp.bresp=br;
        end
        dma='0;
        dma.ar.addr=src; dma.ar.size=2; dma.arvalid=state==AR;
        dma.rready=state==READ;
        dma.aw.addr=dst; dma.aw.size=2;
        dma.awvalid=state==WRITE && !aw_sent;
        dma.wvalid=state==WRITE && !w_sent;
        dma.wdata=data; dma.wstrb=15; dma.wlast=1;
        dma.bready=state==RESP;
    end
    wire [11:0] ra=cpu.ar.addr[11:0];
    stats_t port;
    assign port=stats[ra[6:5]];
    always_ff @(posedge clk) begin
        if (rst) begin
            state<=IDLE; src<=0; dst<=0; count<=0;
            rv<=0; bv<=0; have_aw<=0; done<=0; error<=0; boost<=0;
            aw_sent<=0; w_sent<=0;
        end else begin
            if (rv && cpu.rready) rv<=0;
            if (bv && cpu.bready) bv<=0;
            if (cfg_r && cpu.arvalid && cpu_rsp.arready) begin
                rv<=1; rr<=0;
                case(ra)
                    0: rd<=src;
                    4: rd<=dst;
                    8: rd<=count;
                    12: rd<={29'b0,error,done,busy};
                    16: rd<={31'b0,boost};
                    20: rd<=l2_hits;
                    24: rd<=slc_hits;
                    28: rd<=prefetched;
                    default: if (ra[11:7]==5'd2) begin
                        case(ra[4:0])
                            0: rd<=port.reads;
                            4: rd<=port.writes;
                            8: rd<=port.rbeats;
                            12: rd<=port.wbeats;
                            16: rd<=port.stalls;
                            20: rd<=port.latency;
                            default: begin rd<=0; rr<=2; end
                        endcase
                    end else begin rd<=0; rr<=2; end
                endcase
            end
            if (cfg_w && cpu.awvalid && cpu_rsp.awready) begin
                have_aw<=1; offset<=cpu.aw.addr[11:0];
            end
            if (have_aw && cpu.wvalid) begin
                have_aw<=0; bv<=1; br<=0;
                if (busy || cpu.wstrb!=15 || !cpu.wlast) br<=2;
                else case(offset)
                    0: src<=cpu.wdata;
                    4: dst<=cpu.wdata;
                    8: count<=cpu.wdata;
                    12: begin
                        done<=0; error<=0;
                        if (cpu.wdata[0]) begin
                            if (legal) state<=AR;
                            else begin error<=1; done<=1; end
                        end
                    end
                    16: boost<=cpu.wdata[0];
                    default: br<=2;
                endcase
            end
            case(state)
                AR: if (dma_rsp.arready) state<=READ;
                READ: if (dma_rsp.rvalid) begin
                    if (dma_rsp.rresp!=0 || !dma_rsp.rlast) begin
                        error<=1; done<=1; state<=IDLE;
                    end else begin data<=dma_rsp.rdata; state<=WRITE; end
                end
                WRITE: begin
                    if (dma_rsp.awready) aw_sent<=1;
                    if (dma_rsp.wready) w_sent<=1;
                    if ((aw_sent || dma_rsp.awready) && (w_sent || dma_rsp.wready)) begin
                        state<=RESP; aw_sent<=0; w_sent<=0;
                    end
                end
                RESP: if (dma_rsp.bvalid) begin
                    if (dma_rsp.bresp!=0 || count==4) begin
                        error<=dma_rsp.bresp!=0; done<=1; state<=IDLE;
                    end else begin src<=src+4; dst<=dst+4; count<=count-4; state<=AR; end
                end
                default: ;
            endcase
        end
    end
endmodule
