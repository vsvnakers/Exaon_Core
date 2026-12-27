// Emulation top-level wrapper for Synopsys ZeBu.
// Under `ifdef ZEBU, clock generation binds to zceiClockPort and the AXI4
// interface connects to a ZeBu AXI4 slave transactor / memory model.
module exn_zebu_top #(
    parameter [31:0] RESET_PC            = 32'h8000_0000,
    parameter        ICACHE_INDEX_BITS   = 4,
    parameter        ICACHE_BURST_ENABLE = 1,
    parameter        ENABLE_CLINT        = 1
)(
`ifndef ZEBU
    input  logic        clk,
`endif
    input  logic        rst_n,

    // AXI4 master interface to ZeBu memory transactor / host bridge
    output logic        emu_axi_awvalid,
    input  logic        emu_axi_awready,
    output logic [3:0]  emu_axi_awid,
    output logic [31:0] emu_axi_awaddr,
    output logic [7:0]  emu_axi_awlen,
    output logic [2:0]  emu_axi_awsize,
    output logic [1:0]  emu_axi_awburst,

    output logic        emu_axi_wvalid,
    input  logic        emu_axi_wready,
    output logic [31:0] emu_axi_wdata,
    output logic [3:0]  emu_axi_wstrb,
    output logic        emu_axi_wlast,

    input  logic        emu_axi_bvalid,
    output logic        emu_axi_bready,
    input  logic [3:0]  emu_axi_bid,
    input  logic [1:0]  emu_axi_bresp,

    output logic        emu_axi_arvalid,
    input  logic        emu_axi_arready,
    output logic [3:0]  emu_axi_arid,
    output logic [31:0] emu_axi_araddr,
    output logic [7:0]  emu_axi_arlen,
    output logic [2:0]  emu_axi_arsize,
    output logic [1:0]  emu_axi_arburst,

    input  logic        emu_axi_rvalid,
    output logic        emu_axi_rready,
    input  logic [3:0]  emu_axi_rid,
    input  logic [31:0] emu_axi_rdata,
    input  logic [1:0]  emu_axi_rresp,
    input  logic        emu_axi_rlast,

    // Emulation observability pins (for ZeBu triggers / DPI status polling)
    output logic        emu_retire_valid,
    output logic        emu_retire_ebreak,
    output logic [31:0] emu_retire_pc,
    output logic        emu_bus_fault,
    output logic [31:0] emu_debug_pc,
    output logic [31:0] emu_debug_a0
);
`ifdef ZEBU
    logic clk;
    zceiClockPort u_zebu_clk (
        .cclock (clk)
    );
`endif

    exn_axi4_top #(
        .RESET_PC            (RESET_PC),
        .ICACHE_INDEX_BITS   (ICACHE_INDEX_BITS),
        .ICACHE_BURST_ENABLE (ICACHE_BURST_ENABLE),
        .ENABLE_CLINT        (ENABLE_CLINT)
    ) u_dut (
        .clk           (clk),
        .rst_n         (rst_n),
        /* verilator lint_off PINCONNECTEMPTY */
        .uart_tx_valid (),
        .uart_tx_data  (),
        .uart_rx_valid (1'b0),
        .uart_rx_data  (8'h00),
        .uart_rx_ready (),
        /* verilator lint_on PINCONNECTEMPTY */
        .m_axi_awvalid (emu_axi_awvalid),
        .m_axi_awready (emu_axi_awready),
        .m_axi_awid    (emu_axi_awid),
        .m_axi_awaddr  (emu_axi_awaddr),
        .m_axi_awlen   (emu_axi_awlen),
        .m_axi_awsize  (emu_axi_awsize),
        .m_axi_awburst (emu_axi_awburst),
        .m_axi_wvalid  (emu_axi_wvalid),
        .m_axi_wready  (emu_axi_wready),
        .m_axi_wdata   (emu_axi_wdata),
        .m_axi_wstrb   (emu_axi_wstrb),
        .m_axi_wlast   (emu_axi_wlast),
        .m_axi_bvalid  (emu_axi_bvalid),
        .m_axi_bready  (emu_axi_bready),
        .m_axi_bid     (emu_axi_bid),
        .m_axi_bresp   (emu_axi_bresp),
        .m_axi_arvalid (emu_axi_arvalid),
        .m_axi_arready (emu_axi_arready),
        .m_axi_arid    (emu_axi_arid),
        .m_axi_araddr  (emu_axi_araddr),
        .m_axi_arlen   (emu_axi_arlen),
        .m_axi_arsize  (emu_axi_arsize),
        .m_axi_arburst (emu_axi_arburst),
        .m_axi_rvalid  (emu_axi_rvalid),
        .m_axi_rready  (emu_axi_rready),
        .m_axi_rid     (emu_axi_rid),
        .m_axi_rdata   (emu_axi_rdata),
        .m_axi_rresp   (emu_axi_rresp),
        .m_axi_rlast   (emu_axi_rlast),
        .retire_valid         (emu_retire_valid),
        .retire_ebreak        (emu_retire_ebreak),
        .retire_pc            (emu_retire_pc),
        /* verilator lint_off PINCONNECTEMPTY */
        .retire_inst          (),
        .retire_wen           (),
        .retire_rd            (),
        .retire_wdata         (),
        .retire2_valid         (),
        .retire2_pc            (),
        .retire2_inst          (),
        .retire2_wen           (),
        .retire2_rd            (),
        .retire2_wdata         (),
        .retire_trap          (),
        .retire_irq           (),
        .retire_trap_pc       (),
        .retire_trap_cause    (),
        /* verilator lint_on PINCONNECTEMPTY */
        .bus_fault            (emu_bus_fault),
        .debug_pc             (emu_debug_pc),
        .debug_a0             (emu_debug_a0),
        /* verilator lint_off PINCONNECTEMPTY */
        .perf_icache_hit      (),
        .perf_icache_miss     (),
        .perf_dcache_hit      (),
        .perf_dcache_miss     (),
        .perf_branch_resolved (),
        .perf_branch_mispred  ()
        /* verilator lint_on PINCONNECTEMPTY */
    );
endmodule
