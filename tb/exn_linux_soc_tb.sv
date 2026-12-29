// Adapter for the original Linux simulator. Debug taps are simulation-only.
module exn_linux_soc_tb import exn_bus_pkg::*; #(parameter int L1_BITS=8) (
    input logic [2:0] keys, input logic [1:0] mode,
    output logic pixel_valid,sof,eol,eof, output logic [31:0] pixels,
    output logic [31:0] work_cycles,commands,
    input logic clk,rst_n,uart_rx_valid, input logic [7:0] uart_rx_data,
    output logic uart_rx_ready,uart_tx_valid, output logic [7:0] uart_tx_data,
    output logic m_axi_arvalid,m_axi_awvalid,m_axi_wvalid,m_axi_wlast,m_axi_rready,m_axi_bready,
    input logic m_axi_arready,m_axi_awready,m_axi_wready,m_axi_rvalid,m_axi_rlast,m_axi_bvalid,
    input logic [6:0] m_axi_rid,m_axi_bid, output logic [6:0] m_axi_arid,m_axi_awid,
    output logic [31:0] m_axi_araddr,m_axi_awaddr,m_axi_wdata, input logic [31:0] m_axi_rdata,
    output logic [7:0] m_axi_arlen,m_axi_awlen, output logic [3:0] m_axi_wstrb,
    input logic [1:0] m_axi_rresp,m_axi_bresp,
    output logic [31:0] debug_pc,debug_a0,retire_trap_pc,retire_trap_cause,
    output logic bus_fault,retire_valid,retire2_valid,retire_ebreak,retire_trap,
    output logic perf_icache_hit,perf_icache_miss,perf_dcache_hit,perf_dcache_miss,
    output logic perf_branch_resolved,perf_branch_mispred
);
    req_t mem;
    rsp_t mem_rsp;
    assign work_cycles=dut.video.engine.work_cycles;
    assign commands=dut.video.engine.commands;
    exn_soc #(.L1_BITS(L1_BITS)) dut(.keys,.mode,.pixel_valid,.pixel_ready(1'b1),.pixels,.sof,.eol,.eof,
        .clk,.rst_n,.gpu('0),.npu('0),.gpu_rsp(),.npu_rsp(),.mem,.mem_rsp,
        .uart_rx_valid,.uart_rx_data,.uart_tx_valid,.uart_tx_data,.uart_rx_ready,
        .stats(),.l2_hits(),.slc_hits(),.prefetched(),.dma_done());
    assign {m_axi_arvalid,m_axi_awvalid,m_axi_wvalid,m_axi_wlast,m_axi_rready,m_axi_bready}=
        {mem.arvalid,mem.awvalid,mem.wvalid,mem.wlast,mem.rready,mem.bready};
    assign {m_axi_arid,m_axi_awid,m_axi_araddr,m_axi_awaddr,m_axi_wdata,m_axi_arlen,m_axi_awlen,m_axi_wstrb}=
        {mem.ar.id,mem.aw.id,mem.ar.addr,mem.aw.addr,mem.wdata,mem.ar.len,mem.aw.len,mem.wstrb};
    assign mem_rsp={m_axi_arready,m_axi_awready,m_axi_wready,m_axi_rvalid,m_axi_rlast,
                    m_axi_bvalid,m_axi_rdata,m_axi_rresp,m_axi_bresp,m_axi_rid,m_axi_bid};
    assign debug_pc=dut.core.debug_pc;
    assign debug_a0=dut.core.debug_a0;
    assign retire_trap_pc=dut.core.retire_trap_pc;
    assign retire_trap_cause=dut.core.retire_trap_cause;
    assign bus_fault=dut.core.bus_fault;
    assign retire_valid=dut.core.retire_valid;
    assign retire2_valid=dut.core.retire2_valid;
    assign retire_ebreak=dut.core.retire_ebreak;
    assign retire_trap=dut.core.retire_trap;
    assign perf_icache_hit=dut.core.perf_icache_hit;
    assign perf_icache_miss=dut.core.perf_icache_miss;
    assign perf_dcache_hit=dut.core.perf_dcache_hit;
    assign perf_dcache_miss=dut.core.perf_dcache_miss;
    assign perf_branch_resolved=dut.core.perf_branch_resolved;
    assign perf_branch_mispred=dut.core.perf_branch_mispred;
endmodule
