// Two independently arbitrated targets. Capture the route from Ax until
// RLAST/B, including when the requester changes its next address early.
module exn_xbar import exn_bus_pkg::*; #(
    parameter int L2_BITS=12, SLC_BITS=14,
    parameter bit PREFETCH=1, SLC_TWO_WAY=0
)(
    input logic clk,rst,boost,
    input req_t s[4],output rsp_t p[4],
    output req_t mem,input rsp_t mem_rsp,
    output stats_t stats[4],
    output logic [31:0] l2_hits,slc_hits,prefetched
);
    req_t ext[4],sp[4],ram;
    rsp_t ext_rsp[4],sp_rsp[4],ram_rsp;
    stats_t dram_stats[4],sp_stats[4];
    exn_fabric #(.L2_BITS(L2_BITS),.SLC_BITS(SLC_BITS),.SLC_TWO_WAY(SLC_TWO_WAY),.PREFETCH(PREFETCH)) dram(
        .clk,.rst,.boost,.s(ext),.p(ext_rsp),.m(mem),.q(mem_rsp),.stats(dram_stats),
        .l2_hits,.slc_hits,.prefetched);
    exn_fabric #(.L2_BITS(0),.SLC_BITS(0),.PREFETCH(0)) local_bus(
        .clk,.rst,.boost,.s(sp),.p(sp_rsp),.m(ram),.q(ram_rsp),.stats(sp_stats),
        .l2_hits(),.slc_hits(),.prefetched());
    exn_scratchpad scratch(.clk,.rst,.req(ram),.rsp(ram_rsp));
    for (genvar i=0;i<4;i++) begin : ports
        logic reading,writing,read_target,write_target;
        wire rs=reading ? read_target : s[i].ar.addr[31:16]==16'h5000;
        wire ws=writing ? write_target : s[i].aw.addr[31:16]==16'h5000;
        always_comb begin
            ext[i]=s[i]; sp[i]=s[i];
            ext[i].arvalid=s[i].arvalid && !rs && !reading;
            sp[i].arvalid=s[i].arvalid && rs && !reading;
            ext[i].awvalid=s[i].awvalid && !ws && !writing;
            sp[i].awvalid=s[i].awvalid && ws && !writing;
            ext[i].wvalid=s[i].wvalid && !ws;
            sp[i].wvalid=s[i].wvalid && ws;
            ext[i].rready=s[i].rready && !rs;
            sp[i].rready=s[i].rready && rs;
            ext[i].bready=s[i].bready && !ws;
            sp[i].bready=s[i].bready && ws;
            p[i]=rs ? sp_rsp[i] : ext_rsp[i];
            p[i].arready=p[i].arready && !reading;
            p[i].awready=!writing && (ws ? sp_rsp[i].awready : ext_rsp[i].awready);
            p[i].wready=ws ? sp_rsp[i].wready : ext_rsp[i].wready;
            p[i].bvalid=ws ? sp_rsp[i].bvalid : ext_rsp[i].bvalid;
            p[i].bid=ws ? sp_rsp[i].bid : ext_rsp[i].bid;
            p[i].bresp=ws ? sp_rsp[i].bresp : ext_rsp[i].bresp;
        end
        always_ff @(posedge clk) begin
            if (rst) begin reading<=0; writing<=0; end
            else begin
                if (s[i].arvalid && p[i].arready) begin reading<=1; read_target<=rs; end
                if (s[i].awvalid && p[i].awready) begin writing<=1; write_target<=ws; end
                if (s[i].rready && p[i].rvalid && p[i].rlast) reading<=0;
                if (s[i].bready && p[i].bvalid) writing<=0;
            end
        end
        assign stats[i].reads=dram_stats[i].reads+sp_stats[i].reads;
        assign stats[i].writes=dram_stats[i].writes+sp_stats[i].writes;
        assign stats[i].rbeats=dram_stats[i].rbeats+sp_stats[i].rbeats;
        assign stats[i].wbeats=dram_stats[i].wbeats+sp_stats[i].wbeats;
        assign stats[i].stalls=dram_stats[i].stalls+sp_stats[i].stalls;
        assign stats[i].latency=dram_stats[i].latency+sp_stats[i].latency;
    end
endmodule
