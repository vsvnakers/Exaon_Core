module exn_axi4_top #(
    parameter [31:0] RESET_PC            = 32'h8000_0000,
    parameter        ICACHE_INDEX_BITS   = 4,
    parameter        ICACHE_BURST_ENABLE = 0,
    parameter        DCACHE_INDEX_BITS   = 4,
    parameter        ENABLE_CLINT        = 1,
    parameter [15:0] CLINT_BASE_HI       = 16'h0200,
    parameter        MTIME_DIV           = 1,
    parameter        ENABLE_PLIC         = 0,
    parameter        ENABLE_UART         = 0,
    parameter        DUAL_ISSUE          = 1,
    parameter        L2_INDEX_BITS       = 0,
    parameter        UART_TX_CYCLES = 0
)(
    input         clk,
    input         rst_n,

    // Optional serial console ports (active when ENABLE_UART=1)
    output        uart_tx_valid,
    output [7:0]  uart_tx_data,
    input         uart_rx_valid,
    input  [7:0]  uart_rx_data,
    output        uart_rx_ready,

    // AXI4 master write address channel
    output        m_axi_awvalid,
    input         m_axi_awready,
    output [3:0]  m_axi_awid,
    output [31:0] m_axi_awaddr,
    output [7:0]  m_axi_awlen,
    output [2:0]  m_axi_awsize,
    output [1:0]  m_axi_awburst,

    // AXI4 master write data channel
    output        m_axi_wvalid,
    input         m_axi_wready,
    output [31:0] m_axi_wdata,
    output [3:0]  m_axi_wstrb,
    output        m_axi_wlast,

    // AXI4 master write response channel
    input         m_axi_bvalid,
    output        m_axi_bready,
    input  [3:0]  m_axi_bid,
    input  [1:0]  m_axi_bresp,

    // AXI4 master read address channel
    output        m_axi_arvalid,
    input         m_axi_arready,
    output [3:0]  m_axi_arid,
    output [31:0] m_axi_araddr,
    output [7:0]  m_axi_arlen,
    output [2:0]  m_axi_arsize,
    output [1:0]  m_axi_arburst,

    // AXI4 master read data channel
    input         m_axi_rvalid,
    output        m_axi_rready,
    input  [3:0]  m_axi_rid,
    input  [31:0] m_axi_rdata,
    input  [1:0]  m_axi_rresp,
    input         m_axi_rlast,

    // Retire & status observability
    output        retire_valid,
    output        retire_ebreak,
    output [31:0] retire_pc,
    output [31:0] retire_inst,
    output        retire_wen,
    output [4:0]  retire_rd,
    output [31:0] retire_wdata,
    output retire2_valid,
    output [31:0] retire2_pc,
    output [31:0] retire2_inst,
    output retire2_wen,
    output [4:0] retire2_rd,
    output [31:0] retire2_wdata,
    output        retire_trap,
    output        retire_irq,
    output [31:0] retire_trap_pc,
    output [31:0] retire_trap_cause,
    output        bus_fault,
    output [31:0] debug_pc,
    output [31:0] debug_a0,

    // Performance event pulses
    output        perf_icache_hit,
    output        perf_icache_miss,
    output        perf_dcache_hit,
    output        perf_dcache_miss,
    output        perf_branch_resolved,
    output        perf_branch_mispred
);
    wire rst = ~rst_n;

    assign m_axi_awid    = 4'd0;
    assign m_axi_awburst = 2'b01;

    assign m_axi_arid    = 4'd0;
    assign m_axi_arburst = 2'b01;

    // Single-ID in-order master: response IDs are ignored.
    /* verilator lint_off UNUSEDSIGNAL */
    wire [7:0] unused_axi_ids = {m_axi_bid, m_axi_rid};
    /* verilator lint_on UNUSEDSIGNAL */

    exn_core #(
        .RESET_PC            (RESET_PC),
        .ICACHE_INDEX_BITS   (ICACHE_INDEX_BITS),
        .DUAL_ISSUE          (DUAL_ISSUE),
        .ICACHE_BURST_ENABLE (ICACHE_BURST_ENABLE),
        .L2_INDEX_BITS       (L2_INDEX_BITS),
        .DCACHE_INDEX_BITS   (DCACHE_INDEX_BITS),
        .ENABLE_CLINT        (ENABLE_CLINT),
        .CLINT_BASE_HI       (CLINT_BASE_HI),
        .MTIME_DIV           (MTIME_DIV),
        .ENABLE_PLIC         (ENABLE_PLIC),
        .UART_TX_CYCLES(UART_TX_CYCLES),
        .ENABLE_UART         (ENABLE_UART)
    ) u_core (
        .clk                  (clk),
        .rst                  (rst),
        .debug_pc             (debug_pc),
        .debug_a0             (debug_a0),
        .uart_tx_valid        (uart_tx_valid),
        .uart_tx_data         (uart_tx_data),
        .uart_rx_valid        (uart_rx_valid),
        .uart_rx_data         (uart_rx_data),
        .uart_rx_ready        (uart_rx_ready),
        .retire_valid         (retire_valid),
        .retire_ebreak        (retire_ebreak),
        .retire_pc            (retire_pc),
        .retire_inst          (retire_inst),
        .retire_wen           (retire_wen),
        .retire_rd            (retire_rd),
        .retire_wdata         (retire_wdata),
        .retire2_valid         (retire2_valid),
        .retire2_pc            (retire2_pc),
        .retire2_inst          (retire2_inst),
        .retire2_wen           (retire2_wen),
        .retire2_rd            (retire2_rd),
        .retire2_wdata         (retire2_wdata),
        .retire_trap          (retire_trap),
        .retire_irq           (retire_irq),
        .retire_trap_pc       (retire_trap_pc),
        .retire_trap_cause    (retire_trap_cause),
        .bus_fault            (bus_fault),
        .perf_icache_hit      (perf_icache_hit),
        .perf_icache_miss     (perf_icache_miss),
        .perf_dcache_hit      (perf_dcache_hit),
        .perf_dcache_miss     (perf_dcache_miss),
        .perf_branch_resolved (perf_branch_resolved),
        .perf_branch_mispred  (perf_branch_mispred),
        .arvalid              (m_axi_arvalid),
        .arready              (m_axi_arready),
        .araddr               (m_axi_araddr),
        .arlen                (m_axi_arlen),
        .arsize               (m_axi_arsize),
        .rvalid               (m_axi_rvalid),
        .rlast                (m_axi_rlast),
        .rready               (m_axi_rready),
        .rdata                (m_axi_rdata),
        .rresp                (m_axi_rresp),
        .awvalid              (m_axi_awvalid),
        .awready              (m_axi_awready),
        .awaddr               (m_axi_awaddr),
        .awlen                (m_axi_awlen),
        .awsize               (m_axi_awsize),
        .wvalid               (m_axi_wvalid),
        .wready               (m_axi_wready),
        .wdata                (m_axi_wdata),
        .wstrb                (m_axi_wstrb),
        .wlast                (m_axi_wlast),
        .bvalid               (m_axi_bvalid),
        .bready               (m_axi_bready),
        .bresp                (m_axi_bresp)
    );
endmodule
