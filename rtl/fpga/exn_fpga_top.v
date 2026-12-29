// Portable integration boundary. Connect vendor controllers on their AXI side.
// One CPU read and one CPU write may be in flight independently. The internal
// arbiter holds each address through RLAST or B, including W-before-AW.
module exn_fpga_top #(
    parameter integer CLK_HZ = 50000000,
    parameter integer BAUD = 115200,
    parameter integer L1_BITS = 7,
    parameter integer MTIME_DIV = CLK_HZ/1000000,
    parameter [31:0] RESET_PC = 32'h80000000,
    parameter [31:0] DDR_BASE = 0,
    parameter ENABLE_PCIE = 1,
    parameter ENABLE_IO = 1
)(
    input clk, rst_n, boot_ready,
    output cpu_reset_n,
    input uart_rx,
    output uart_tx, uart_rx_error,
    output [31:0] debug_pc,
    output bus_fault,
    output        m_ddr_awvalid,
    input         m_ddr_awready,
    output [3:0]  m_ddr_awid,
    output [31:0] m_ddr_awaddr,
    output [7:0]  m_ddr_awlen,
    output [2:0]  m_ddr_awsize,
    output [1:0]  m_ddr_awburst,
    output        m_ddr_wvalid,
    input         m_ddr_wready,
    output [31:0] m_ddr_wdata,
    output [3:0]  m_ddr_wstrb,
    output        m_ddr_wlast,
    input         m_ddr_bvalid,
    output        m_ddr_bready,
    input  [3:0]  m_ddr_bid,
    input  [1:0]  m_ddr_bresp,
    output        m_ddr_arvalid,
    input         m_ddr_arready,
    output [3:0]  m_ddr_arid,
    output [31:0] m_ddr_araddr,
    output [7:0]  m_ddr_arlen,
    output [2:0]  m_ddr_arsize,
    output [1:0]  m_ddr_arburst,
    input         m_ddr_rvalid,
    output        m_ddr_rready,
    input  [3:0]  m_ddr_rid,
    input  [31:0] m_ddr_rdata,
    input  [1:0]  m_ddr_rresp,
    input         m_ddr_rlast,
    output [2:0]  m_ddr_arprot,
    output [2:0]  m_ddr_awprot,
    output [3:0]  m_ddr_arcache,
    output [3:0]  m_ddr_awcache,
    output        m_ddr_arlock,
    output        m_ddr_awlock,

    output        m_pcie_awvalid,
    input         m_pcie_awready,
    output [31:0] m_pcie_awaddr,
    output        m_pcie_wvalid,
    input         m_pcie_wready,
    output [31:0] m_pcie_wdata,
    output [3:0]  m_pcie_wstrb,
    input         m_pcie_bvalid,
    output        m_pcie_bready,
    input  [1:0]  m_pcie_bresp,
    output        m_pcie_arvalid,
    input         m_pcie_arready,
    output [31:0] m_pcie_araddr,
    input         m_pcie_rvalid,
    output        m_pcie_rready,
    input  [31:0] m_pcie_rdata,
    input  [1:0]  m_pcie_rresp,
    output [2:0]  m_pcie_arprot,
    output [2:0]  m_pcie_awprot,

    output        m_io_awvalid,
    input         m_io_awready,
    output [31:0] m_io_awaddr,
    output        m_io_wvalid,
    input         m_io_wready,
    output [31:0] m_io_wdata,
    output [3:0]  m_io_wstrb,
    input         m_io_bvalid,
    output        m_io_bready,
    input  [1:0]  m_io_bresp,
    output        m_io_arvalid,
    input         m_io_arready,
    output [31:0] m_io_araddr,
    input         m_io_rvalid,
    output        m_io_rready,
    input  [31:0] m_io_rdata,
    input  [1:0]  m_io_rresp,
    output [2:0]  m_io_arprot,
    output [2:0]  m_io_awprot
);
    localparam integer TICKS = (CLK_HZ + BAUD/2)/BAUD;
    (* ASYNC_REG = "TRUE" *) reg [1:0] start;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) start <= 0;
        else start <= {start[0],boot_ready};
    assign cpu_reset_n = start[1];

    wire tx_valid, rx_valid, rx_ready;
    wire [7:0] tx_data, rx_data;
    exn_uart_pins #(.TICKS(TICKS)) serial(
        .clk(clk), .rst_n(cpu_reset_n), .tx_valid(tx_valid), .tx_data(tx_data),
        .rx_valid(rx_valid), .rx_ready(rx_ready), .rx_data(rx_data),
        .rx(uart_rx), .tx(uart_tx), .rx_error(uart_rx_error)
    );

    wire        awvalid;
    wire        awready;
    wire [31:0] awaddr;
    wire [7:0]  awlen;
    wire        wvalid;
    wire        wready;
    wire [31:0] wdata;
    wire [3:0]  wstrb;
    wire        bvalid;
    wire        bready;
    wire [1:0]  bresp;
    wire        arvalid;
    wire        arready;
    wire [31:0] araddr;
    wire [7:0]  arlen;
    wire        rvalid;
    wire        rready;
    wire [31:0] rdata;
    wire [1:0]  rresp;
    wire        rlast;

    exn_axi4_top #(
        .RESET_PC(RESET_PC), .ICACHE_INDEX_BITS(L1_BITS), .DCACHE_INDEX_BITS(L1_BITS),
        .ICACHE_BURST_ENABLE(1), .ENABLE_CLINT(1), .MTIME_DIV(MTIME_DIV),
        .ENABLE_UART(1), .UART_TX_CYCLES(10*TICKS), .ENABLE_PLIC(1)
    ) cpu(
        .clk(clk), .rst_n(cpu_reset_n), .debug_pc(debug_pc), .bus_fault(bus_fault),
        .uart_tx_valid(tx_valid), .uart_tx_data(tx_data),
        .uart_rx_valid(rx_valid), .uart_rx_ready(rx_ready), .uart_rx_data(rx_data),
        .m_axi_awvalid(awvalid),
        .m_axi_awready(awready),
        .m_axi_awid(m_ddr_awid),
        .m_axi_awaddr(awaddr),
        .m_axi_awlen(awlen),
        .m_axi_awsize(m_ddr_awsize),
        .m_axi_awburst(m_ddr_awburst),
        .m_axi_wvalid(wvalid),
        .m_axi_wready(wready),
        .m_axi_wdata(wdata),
        .m_axi_wstrb(wstrb),
        .m_axi_wlast(m_ddr_wlast),
        .m_axi_bvalid(bvalid),
        .m_axi_bready(bready),
        .m_axi_bid(m_ddr_bid),
        .m_axi_bresp(bresp),
        .m_axi_arvalid(arvalid),
        .m_axi_arready(arready),
        .m_axi_arid(m_ddr_arid),
        .m_axi_araddr(araddr),
        .m_axi_arlen(arlen),
        .m_axi_arsize(m_ddr_arsize),
        .m_axi_arburst(m_ddr_arburst),
        .m_axi_rvalid(rvalid),
        .m_axi_rready(rready),
        .m_axi_rid(m_ddr_rid),
        .m_axi_rdata(rdata),
        .m_axi_rresp(rresp),
        .m_axi_rlast(rlast),
        /* verilator lint_off PINCONNECTEMPTY */
        .retire_valid(), .retire_ebreak(), .retire_pc(), .retire_inst(),
        .retire_wen(), .retire_rd(), .retire_wdata(), .retire2_valid(),
        .retire2_pc(), .retire2_inst(), .retire2_wen(), .retire2_rd(), .retire2_wdata(),
        .retire_trap(), .retire_irq(), .retire_trap_pc(), .retire_trap_cause(),
        .debug_a0(), .perf_icache_hit(), .perf_icache_miss(),
        .perf_dcache_hit(), .perf_dcache_miss(),
        .perf_branch_resolved(), .perf_branch_mispred()
        /* verilator lint_on PINCONNECTEMPTY */
    );

    // DDR keeps INCR bursts. PCIe bridge and peripheral registers accept
    // single-beat accesses only. Lite addresses are window-relative.
    wire rd_ddr = araddr[31:28] == 4'h8;
    wire wr_ddr = awaddr[31:28] == 4'h8;
    wire rd_pcie = ENABLE_PCIE != 0 && araddr[31:28] == 4'h6 && arlen == 0;
    wire wr_pcie = ENABLE_PCIE != 0 && awaddr[31:28] == 4'h6 && awlen == 0;
    wire rd_io = ENABLE_IO != 0 && araddr[31:28] == 4'h4 && arlen == 0;
    wire wr_io = ENABLE_IO != 0 && awaddr[31:28] == 4'h4 && awlen == 0;

    // Return DECERR locally for disabled / unmapped windows. The CPU
    // presents AW and first W together, and consumes B only after WLAST.
    reg [8:0] bad_reads;
    reg bad_write;
    always @(posedge clk) begin
        if (!cpu_reset_n) begin
            bad_reads <= 0;
            bad_write <= 0;
        end else begin
            if (arvalid && !rd_ddr && !rd_pcie && !rd_io)
                bad_reads <= {1'b0,arlen} + 1'b1;
            else if (bad_reads != 0 && rready) bad_reads <= bad_reads - 1'b1;
            if (wvalid && m_ddr_wlast && !wr_ddr && !wr_pcie && !wr_io)
                bad_write <= 1;
            else if (bready) bad_write <= 0;
        end
    end

    assign m_ddr_arcache = 4'b0011;
    assign m_ddr_awcache = 4'b0011;
    assign m_ddr_arlock = 0;
    assign m_ddr_awlock = 0;
    assign m_ddr_arlen = arlen;
    assign m_ddr_awlen = awlen;

    assign m_ddr_awvalid = awvalid && wr_ddr && cpu_reset_n;
    assign m_ddr_awaddr = DDR_BASE + {4'b0,awaddr[27:0]};
    assign m_ddr_wvalid = wvalid && wr_ddr && cpu_reset_n;
    assign m_ddr_wdata = wdata;
    assign m_ddr_wstrb = wstrb;
    assign m_ddr_bready = bready && wr_ddr && cpu_reset_n;
    assign m_ddr_arvalid = arvalid && rd_ddr && cpu_reset_n;
    assign m_ddr_araddr = DDR_BASE + {4'b0,araddr[27:0]};
    assign m_ddr_rready = rready && rd_ddr && cpu_reset_n;
    assign m_ddr_arprot = 3'b000;
    assign m_ddr_awprot = 3'b000;

    assign m_pcie_awvalid = awvalid && wr_pcie && cpu_reset_n;
    assign m_pcie_awaddr = {4'b0,awaddr[27:2],2'b00};
    assign m_pcie_wvalid = wvalid && wr_pcie && cpu_reset_n;
    assign m_pcie_wdata = wdata;
    assign m_pcie_wstrb = wstrb;
    assign m_pcie_bready = bready && wr_pcie && cpu_reset_n;
    assign m_pcie_arvalid = arvalid && rd_pcie && cpu_reset_n;
    assign m_pcie_araddr = {4'b0,araddr[27:2],2'b00};
    assign m_pcie_rready = rready && rd_pcie && cpu_reset_n;
    assign m_pcie_arprot = 3'b000;
    assign m_pcie_awprot = 3'b000;

    assign m_io_awvalid = awvalid && wr_io && cpu_reset_n;
    assign m_io_awaddr = {4'b0,awaddr[27:2],2'b00};
    assign m_io_wvalid = wvalid && wr_io && cpu_reset_n;
    assign m_io_wdata = wdata;
    assign m_io_wstrb = wstrb;
    assign m_io_bready = bready && wr_io && cpu_reset_n;
    assign m_io_arvalid = arvalid && rd_io && cpu_reset_n;
    assign m_io_araddr = {4'b0,araddr[27:2],2'b00};
    assign m_io_rready = rready && rd_io && cpu_reset_n;
    assign m_io_arprot = 3'b000;
    assign m_io_awprot = 3'b000;

    assign arready = rd_ddr ? m_ddr_arready : rd_pcie ? m_pcie_arready : rd_io ? m_io_arready : 1'b1;
    assign rvalid = rd_ddr ? m_ddr_rvalid : rd_pcie ? m_pcie_rvalid : rd_io ? m_io_rvalid : bad_reads != 0;
    assign rdata = rd_ddr ? m_ddr_rdata : rd_pcie ? m_pcie_rdata : rd_io ? m_io_rdata : 0;
    assign rresp = rd_ddr ? m_ddr_rresp : rd_pcie ? m_pcie_rresp : rd_io ? m_io_rresp : 2'b11;
    assign rlast = rd_ddr ? m_ddr_rlast : rd_pcie || rd_io || bad_reads == 1;
    assign awready = wr_ddr ? m_ddr_awready : wr_pcie ? m_pcie_awready : wr_io ? m_io_awready : 1'b1;
    assign wready = wr_ddr ? m_ddr_wready : wr_pcie ? m_pcie_wready : wr_io ? m_io_wready : 1'b1;
    assign bvalid = wr_ddr ? m_ddr_bvalid : wr_pcie ? m_pcie_bvalid : wr_io ? m_io_bvalid : bad_write;
    assign bresp = wr_ddr ? m_ddr_bresp : wr_pcie ? m_pcie_bresp : wr_io ? m_io_bresp : 2'b11;
endmodule
