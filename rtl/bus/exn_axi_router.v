module exn_axi_router #(
    parameter        ENABLE_CLINT  = 1,
    parameter [15:0] CLINT_BASE_HI = 16'h0200,
    parameter        MTIME_DIV     = 1,
    parameter        ENABLE_PLIC   = 0,
    parameter        ENABLE_UART   = 0,
    parameter        UART_TX_CYCLES = 0
)(
    input         clk,
    input         rst,
    output        sw_irq,
    output        timer_irq,
    output        ext_irq_m,
    output        ext_irq_s,
    output [63:0] mtime_out,
    output        uart_tx_valid,
    output [7:0]  uart_tx_data,
    input         uart_rx_valid,
    input  [7:0]  uart_rx_data,
    output        uart_rx_ready,

    input         arvalid,
    output        arready,
    input  [31:0] araddr,
    output        rvalid,
    output        rlast,
    input         rready,
    output [31:0] rdata,
    output [1:0]  rresp,
    input         awvalid,
    output        awready,
    input  [31:0] awaddr,
    input         wvalid,
    output        wready,
    input  [31:0] wdata,
    input  [3:0]  wstrb,
    output        bvalid,
    input         bready,
    output [1:0]  bresp,

    output        ext_arvalid,
    input         ext_arready,
    output [31:0] ext_araddr,
    input         ext_rvalid,
    input         ext_rlast,
    output        ext_rready,
    input  [31:0] ext_rdata,
    input  [1:0]  ext_rresp,
    output        ext_awvalid,
    input         ext_awready,
    output [31:0] ext_awaddr,
    output        ext_wvalid,
    input         ext_wready,
    output [31:0] ext_wdata,
    output [3:0]  ext_wstrb,
    input         ext_bvalid,
    output        ext_bready,
    input  [1:0]  ext_bresp
);
    wire clint_rd = (ENABLE_CLINT != 0) && (araddr[31:16] == CLINT_BASE_HI);
    wire clint_wr = (ENABLE_CLINT != 0) && (awaddr[31:16] == CLINT_BASE_HI);
    wire plic_rd  = (ENABLE_PLIC  != 0) && (araddr[31:26] == 6'b0000_11);
    wire plic_wr  = (ENABLE_PLIC  != 0) && (awaddr[31:26] == 6'b0000_11);
    wire uart_rd  = (ENABLE_UART  != 0) && (araddr[31:12] == 20'h10000);
    wire uart_wr  = (ENABLE_UART  != 0) && (awaddr[31:12] == 20'h10000);
    wire ext_rd   = !clint_rd && !plic_rd && !uart_rd;
    wire ext_wr   = !clint_wr && !plic_wr && !uart_wr;

    wire        clint_arready, clint_rvalid, clint_awready, clint_wready, clint_bvalid;
    wire [31:0] clint_rdata;
    wire [1:0]  clint_rresp, clint_bresp;

    wire        plic_arready, plic_rvalid, plic_awready, plic_wready, plic_bvalid;
    wire [31:0] plic_rdata;
    wire [1:0]  plic_rresp, plic_bresp;

    wire        uart_arready, uart_rvalid, uart_awready, uart_wready, uart_bvalid;
    wire [31:0] uart_rdata;
    wire [1:0]  uart_rresp, uart_bresp;
    wire        uart_irq;

    assign arready = clint_rd ? clint_arready :
                     plic_rd  ? plic_arready  :
                     uart_rd  ? uart_arready  : ext_arready;
    assign rvalid  = clint_rd ? clint_rvalid  :
                     plic_rd  ? plic_rvalid   :
                     uart_rd  ? uart_rvalid   : ext_rvalid;
    assign rlast   = ext_rd   ? ext_rlast     : 1'b1;
    assign rdata   = clint_rd ? clint_rdata   :
                     plic_rd  ? plic_rdata    :
                     uart_rd  ? uart_rdata    : ext_rdata;
    assign rresp   = clint_rd ? clint_rresp   :
                     plic_rd  ? plic_rresp    :
                     uart_rd  ? uart_rresp    : ext_rresp;

    assign awready = clint_wr ? clint_awready :
                     plic_wr  ? plic_awready  :
                     uart_wr  ? uart_awready  : ext_awready;
    assign wready  = clint_wr ? clint_wready  :
                     plic_wr  ? plic_wready   :
                     uart_wr  ? uart_wready   : ext_wready;
    assign bvalid  = clint_wr ? clint_bvalid  :
                     plic_wr  ? plic_bvalid   :
                     uart_wr  ? uart_bvalid   : ext_bvalid;
    assign bresp   = clint_wr ? clint_bresp   :
                     plic_wr  ? plic_bresp    :
                     uart_wr  ? uart_bresp    : ext_bresp;

    assign ext_arvalid = arvalid && ext_rd;
    assign ext_araddr  = araddr;
    assign ext_rready  = rready  && ext_rd;
    assign ext_awvalid = awvalid && ext_wr;
    assign ext_awaddr  = awaddr;
    assign ext_wvalid  = wvalid  && ext_wr;
    assign ext_wdata   = wdata;
    assign ext_wstrb   = wstrb;
    assign ext_bready  = bready  && ext_wr;

    generate
        if (ENABLE_CLINT != 0) begin : gen_clint
            exn_clint #(
                .BASE_HI   (CLINT_BASE_HI),
                .MTIME_DIV (MTIME_DIV)
            ) u_clint (
                .clk       (clk),
                .rst       (rst),
                .sw_irq    (sw_irq),
                .timer_irq (timer_irq),
                .mtime_out (mtime_out),
                .arvalid   (arvalid && clint_rd),
                .arready   (clint_arready),
                .araddr    (araddr),
                .rvalid    (clint_rvalid),
                .rready    (rready && clint_rd),
                .rdata     (clint_rdata),
                .rresp     (clint_rresp),
                .awvalid   (awvalid && clint_wr),
                .awready   (clint_awready),
                .awaddr    (awaddr),
                .wvalid    (wvalid && clint_wr),
                .wready    (clint_wready),
                .wdata     (wdata),
                .wstrb     (wstrb),
                .bvalid    (clint_bvalid),
                .bready    (bready && clint_wr),
                .bresp     (clint_bresp)
            );
        end else begin : gen_no_clint
            assign sw_irq        = 1'b0;
            assign timer_irq     = 1'b0;
            assign mtime_out     = 64'b0;
            assign clint_arready = 1'b0;
            assign clint_rvalid  = 1'b0;
            assign clint_rdata   = 32'b0;
            assign clint_rresp   = 2'b00;
            assign clint_awready = 1'b0;
            assign clint_wready  = 1'b0;
            assign clint_bvalid  = 1'b0;
            assign clint_bresp   = 2'b00;
        end

        if (ENABLE_UART != 0) begin : gen_uart
            exn_uart16550 #(.TX_CYCLES(UART_TX_CYCLES)) u_uart (
                .clk      (clk),
                .rst      (rst),
                .arvalid  (arvalid && uart_rd),
                .arready  (uart_arready),
                .araddr   (araddr),
                .rvalid   (uart_rvalid),
                .rready   (rready && uart_rd),
                .rdata    (uart_rdata),
                .rresp    (uart_rresp),
                .awvalid  (awvalid && uart_wr),
                .awready  (uart_awready),
                .awaddr   (awaddr),
                .wvalid   (wvalid && uart_wr),
                .wready   (uart_wready),
                .wdata    (wdata),
                .wstrb    (wstrb),
                .bvalid   (uart_bvalid),
                .bready   (bready && uart_wr),
                .bresp    (uart_bresp),
                .tx_valid (uart_tx_valid),
                .tx_data  (uart_tx_data),
                .rx_valid (uart_rx_valid),
                .rx_data  (uart_rx_data),
                .rx_ready (uart_rx_ready),
                .uart_irq (uart_irq)
            );
        end else begin : gen_no_uart
            /* verilator lint_off UNUSEDSIGNAL */
            wire [8:0] unused_uart_rx = {uart_rx_valid, uart_rx_data};
            /* verilator lint_on UNUSEDSIGNAL */
            assign uart_tx_valid = 1'b0;
            assign uart_tx_data  = 8'h00;
            assign uart_rx_ready = 1'b0;
            assign uart_irq      = 1'b0;
            assign uart_arready  = 1'b0;
            assign uart_rvalid   = 1'b0;
            assign uart_rdata    = 32'b0;
            assign uart_rresp    = 2'b00;
            assign uart_awready  = 1'b0;
            assign uart_wready   = 1'b0;
            assign uart_bvalid   = 1'b0;
            assign uart_bresp    = 2'b00;
        end

        if (ENABLE_PLIC != 0) begin : gen_plic
            exn_plic u_plic (
                .clk       (clk),
                .rst       (rst),
                .arvalid   (arvalid && plic_rd),
                .arready   (plic_arready),
                .araddr    (araddr),
                .rvalid    (plic_rvalid),
                .rready    (rready && plic_rd),
                .rdata     (plic_rdata),
                .rresp     (plic_rresp),
                .awvalid   (awvalid && plic_wr),
                .awready   (plic_awready),
                .awaddr    (awaddr),
                .wvalid    (wvalid && plic_wr),
                .wready    (plic_wready),
                .wdata     (wdata),
                .wstrb     (wstrb),
                .bvalid    (plic_bvalid),
                .bready    (bready && plic_wr),
                .bresp     (plic_bresp),
                .irq_src1  (uart_irq),
                .ext_irq_m (ext_irq_m),
                .ext_irq_s (ext_irq_s)
            );
        end else begin : gen_no_plic
            /* verilator lint_off UNUSEDSIGNAL */
            wire unused_uart_irq = uart_irq;
            /* verilator lint_on UNUSEDSIGNAL */
            assign ext_irq_m    = 1'b0;
            assign ext_irq_s    = 1'b0;
            assign plic_arready = 1'b0;
            assign plic_rvalid  = 1'b0;
            assign plic_rdata   = 32'b0;
            assign plic_rresp   = 2'b00;
            assign plic_awready = 1'b0;
            assign plic_wready  = 1'b0;
            assign plic_bvalid  = 1'b0;
            assign plic_bresp   = 2'b00;
        end
    endgenerate
endmodule
