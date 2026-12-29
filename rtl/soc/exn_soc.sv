// Optional heterogeneous SoC. Keep the original Verilog-2005 CPU top usable
// on its own. The external memory boundary can also feed a downstream LLC.
module exn_soc import exn_bus_pkg::*; #(
    parameter logic [31:0] RESET_PC=32'h80000000,
    parameter int L1_BITS=8, L2_BITS=12, SLC_BITS=14,
    parameter bit PREFETCH=1, SLC_TWO_WAY=0
)(
    input logic clk,rst_n,
    input logic [2:0] keys, input logic [1:0] mode,
    output logic pixel_valid, input logic pixel_ready,
    output logic [31:0] pixels, output logic sof,eol,eof,
    input req_t gpu,npu, output rsp_t gpu_rsp,npu_rsp,
    output req_t mem, input rsp_t mem_rsp,
    input logic uart_rx_valid, input logic [7:0] uart_rx_data,
    output logic uart_rx_ready,uart_tx_valid, output logic [7:0] uart_tx_data,
    output logic dma_done, output stats_t stats[4],
    output logic [31:0] l2_hits,slc_hits,prefetched
);
    wire rst=!rst_n;
    req_t cpu,s[4];
    rsp_t response,p[4];
    logic boost;
    assign s[2]=gpu;
    assign s[3]=npu;
    assign gpu_rsp=p[2];
    assign npu_rsp=p[3];
    req_t system_req;
    rsp_t system_rsp;
    exn_video_mmio video(.clk,.rst_n,.cpu,.rsp(response),.ext(system_req),.reply(system_rsp),
        .keys,.mode,.pixel_valid,.pixel_ready,.pixels,.sof,.eol,.eof);
    exn_dma control(.clk,.rst,.cpu(system_req),.cpu_rsp(system_rsp),.pass_req(s[0]),.pass_rsp(p[0]),
        .dma(s[1]),.dma_rsp(p[1]),.stats,.l2_hits,.slc_hits,.prefetched,.boost,.done(dma_done));
    exn_xbar #(.L2_BITS(L2_BITS),.SLC_BITS(SLC_BITS),.SLC_TWO_WAY(SLC_TWO_WAY),.PREFETCH(PREFETCH)) fabric(
        .clk,.rst,.boost,.s,.p,.mem,.mem_rsp,.stats,.l2_hits,.slc_hits,.prefetched);
    assign cpu.ar.id[6:4]=0;
    assign cpu.aw.id[6:4]=0;
    exn_axi4_top #(.RESET_PC(RESET_PC),.ICACHE_INDEX_BITS(L1_BITS),.DCACHE_INDEX_BITS(L1_BITS),
        .ICACHE_BURST_ENABLE(1),.ENABLE_UART(1),.ENABLE_PLIC(1),.MTIME_DIV(10)) core(
        .clk,.rst_n,.uart_rx_valid,.uart_rx_data,.uart_rx_ready,.uart_tx_data,.uart_tx_valid,
        .m_axi_arvalid(cpu.arvalid),.m_axi_arready(response.arready),.m_axi_araddr(cpu.ar.addr),
        .m_axi_arid(cpu.ar.id[3:0]),.m_axi_arlen(cpu.ar.len),.m_axi_arsize(cpu.ar.size),.m_axi_arburst(),
        .m_axi_awvalid(cpu.awvalid),.m_axi_awready(response.awready),.m_axi_awaddr(cpu.aw.addr),
        .m_axi_awid(cpu.aw.id[3:0]),.m_axi_awlen(cpu.aw.len),.m_axi_awsize(cpu.aw.size),.m_axi_awburst(),
        .m_axi_rready(cpu.rready),.m_axi_rvalid(response.rvalid),.m_axi_rid(response.rid[3:0]),
        .m_axi_rlast(response.rlast),.m_axi_rresp(response.rresp),.m_axi_rdata(response.rdata),
        .m_axi_bready(cpu.bready),.m_axi_bvalid(response.bvalid),.m_axi_bid(response.bid[3:0]),
        .m_axi_bresp(response.bresp),.m_axi_wdata(cpu.wdata),.m_axi_wvalid(cpu.wvalid),
        .m_axi_wready(response.wready),.m_axi_wlast(cpu.wlast),.m_axi_wstrb(cpu.wstrb),
        .retire_valid(),.retire_ebreak(),.retire_pc(),.retire_inst(),.retire_wen(),
        .retire_rd(),.retire_wdata(),.retire2_valid(),.retire2_pc(),.retire2_inst(),
        .retire2_wen(),.retire2_rd(),.retire2_wdata(),.retire_trap(),.retire_irq(),
        .retire_trap_pc(),.retire_trap_cause(),.debug_pc(),.debug_a0(),.bus_fault(),
        .perf_icache_hit(),.perf_icache_miss(),.perf_dcache_hit(),.perf_dcache_miss(),
        .perf_branch_resolved(),.perf_branch_mispred()
    );
endmodule
