// Deterministic device traffic. Fill, read, hit, overwrite and verify each
// line. IDs intentionally collide across clients. Response stalls are local.
module exn_traffic import exn_bus_pkg::*; #(
    parameter logic [31:0] BASE=32'h80800000
)(
    input logic clk,rst_n,enable,alternate,local_only, input logic [31:0] tick,
    output req_t req, input rsp_t rsp, output logic [31:0] checked
);
    logic [31:0] addr,pattern;
    wire [31:0] region = local_only ? (BASE[20] ? 32'h5000c000 : 32'h50008000) :
                         alternate ? BASE + (BASE[20] ? 32'h5b000 : 32'h23000) : BASE;
    logic [1:0] beat;
    logic aw,wd,again;
    enum logic [2:0] {START,WRITE,B,AR,R} state;
    always_comb begin
        req='0;
        req.aw.addr=addr; req.aw.size=2; req.aw.len=3; req.aw.id=9;
        req.ar=req.aw;
        req.awvalid=state==WRITE && !aw;
        req.wvalid=state==WRITE && !wd;
        req.wlast=beat==3; req.wdata=pattern^{30'd0,beat}; req.wstrb=15;
        req.arvalid=state==AR;
        req.rready=state==R && tick[2:0]!=3;
        req.bready=state==B && tick[2:0]!=6;
    end
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            addr<=region; state<=START; beat<=0; aw<=0; wd<=0;
            again<=0; checked<=0; pattern<=BASE;
        end else case(state)
            START: if (enable) state<=WRITE;
            WRITE: begin
                if (req.awvalid && rsp.awready) aw<=1;
                if (req.wvalid && rsp.wready) begin
                    beat<=beat+1'b1;
                    if (beat==3) wd<=1;
                end
                if (aw && wd) begin aw<=0; wd<=0; state<=B; end
            end
            B: if (rsp.bvalid && req.bready) begin
                if (rsp.bid!=9 || rsp.bresp!=0) $fatal(1,"bad BID or write response");
                state<=AR;
            end
            AR: if (rsp.arready) state<=R;
            R: if (rsp.rvalid && req.rready) begin
                if (rsp.rid!=9 || rsp.rresp!=0 || rsp.rlast!=(beat==3) ||
                    rsp.rdata!=(pattern^{30'd0,beat})) $fatal(1,"bad device read %h",addr);
                beat<=beat+1'b1;
                if (beat==3) begin
                    checked<=checked+1;
                    again<=!again;
                    if (again) begin
                        addr<=region | ((addr+16)&32'hff0);
                        pattern<=pattern+7;
                        state<=WRITE;
                    end else state<=AR;
                end
            end
            default: state<=START;
        endcase
    end
endmodule

module exn_soc_tb import exn_bus_pkg::*; #(
    parameter int BOOT=0,
    parameter int L1_BITS=7,L2_BITS=12,SLC_BITS=14,
    parameter bit PREFETCH=1, SLC_TWO_WAY=0
)(
    input logic clk,rst_n,stress,alternate,local_only,
    output logic arvalid,awvalid,wvalid,wlast,rready,bready,
    input logic arready,awready,wready,rvalid,rlast,bvalid,
    input logic [6:0] rid,bid, output logic [6:0] arid,awid,
    output logic [31:0] araddr,awaddr,wdata, input logic [31:0] rdata,
    output logic [7:0] arlen,awlen, output logic [2:0] arsize,awsize,
    output logic [3:0] wstrb,
    input logic [1:0] rresp,bresp,
    output logic [31:0] gpu_lines,npu_lines,cpu_stall,latency,cpu_reads,dma_words,
    output logic [31:0] l2_hits,slc_hits,prefetched
);
    req_t gpu,npu,mem;
    rsp_t gpu_rsp,npu_rsp,mem_rsp;
    stats_t stats[4];
    logic [31:0] tick;
    always_ff @(posedge clk) tick<=rst_n ? tick+1 : 0;
    exn_traffic #(.BASE(32'h80800000)) g(.clk,.rst_n,.enable(stress),.alternate,.local_only,.tick,.req(gpu),.rsp(gpu_rsp),.checked(gpu_lines));
    exn_traffic #(.BASE(32'h80900000)) n(.clk,.rst_n,.enable(stress),.alternate,.local_only,.tick,.req(npu),.rsp(npu_rsp),.checked(npu_lines));
    exn_soc #(.RESET_PC(BOOT!=0 ? 32'h80a00000 : 32'h80000000),.L1_BITS(L1_BITS),.L2_BITS(L2_BITS),.SLC_BITS(SLC_BITS),.SLC_TWO_WAY(SLC_TWO_WAY),.PREFETCH(PREFETCH)) dut(
        .keys('0),.mode('0),.pixel_valid(),.pixel_ready(1'b1),.pixels(),.sof(),.eol(),.eof(),
        .clk,.rst_n,.gpu,.npu,.gpu_rsp,.npu_rsp,.mem,.mem_rsp,.stats,.l2_hits,.slc_hits,.prefetched,
        .uart_rx_valid(1'b0),.uart_rx_data(8'd0),.uart_tx_valid(),.uart_tx_data(),.uart_rx_ready(),.dma_done());
    assign cpu_stall=stats[0].stalls;
    assign latency=stats[0].latency;
    assign cpu_reads=stats[0].reads;
    assign dma_words=stats[1].wbeats;
    assign {arvalid,awvalid,wvalid,wlast,rready,bready}= {mem.arvalid,mem.awvalid,mem.wvalid,mem.wlast,mem.rready,mem.bready};
    assign {arid,awid,araddr,awaddr,wdata,arlen,awlen,arsize,awsize,wstrb}=
        {mem.ar.id,mem.aw.id,mem.ar.addr,mem.aw.addr,mem.wdata,mem.ar.len,mem.aw.len,mem.ar.size,mem.aw.size,mem.wstrb};
    assign mem_rsp={arready,awready,wready,rvalid,rlast,bvalid,rdata,rresp,bresp,rid,bid};
endmodule
