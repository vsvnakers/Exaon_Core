module exn_uart16550 #(
    // Zero preserves the simulation byte stream. A fixed-rate serializer
    // needs one complete frame between writes to the holding register.
    parameter TX_CYCLES = 0
) (
    input             clk,
    input             rst,

    // AXI4 slave interface (register offsets 0..7, 1-byte stride)
    input             arvalid,
    output            arready,
    /* verilator lint_off UNUSEDSIGNAL */
    input      [31:0] araddr,
    /* verilator lint_on UNUSEDSIGNAL */
    output reg        rvalid,
    input             rready,
    output reg [31:0] rdata,
    output reg [1:0]  rresp,

    input             awvalid,
    output            awready,
    /* verilator lint_off UNUSEDSIGNAL */
    input      [31:0] awaddr,
    /* verilator lint_on UNUSEDSIGNAL */
    input             wvalid,
    output            wready,
    input      [31:0] wdata,
    /* verilator lint_off UNUSEDSIGNAL */
    input      [3:0]  wstrb,
    /* verilator lint_on UNUSEDSIGNAL */
    output reg        bvalid,
    input             bready,
    output reg [1:0]  bresp,

    // Serial console streams & interrupt
    output reg        tx_valid,
    output reg [7:0]  tx_data,
    input             rx_valid,
    input      [7:0]  rx_data,
    output            rx_ready,
    output            uart_irq
);
    // Standard NS16550A registers
    reg [7:0] ier, lcr, mcr, scr, dll, dlm;
    reg       fifo_en;
    reg       thre_ip;

    // 16-byte RX FIFO
    reg [7:0] rx_fifo [0:15];
    reg [3:0] rx_head, rx_tail;
    reg [4:0] rx_cnt;

    wire       dlab         = lcr[7];
    wire       rx_not_empty = (rx_cnt != 5'd0);
    wire       rx_not_full  = (rx_cnt < 5'd16);
    wire [7:0] rx_front     = rx_not_empty ? rx_fifo[rx_head] : 8'h00;

    wire       rx_irq_en    = ier[0] && rx_not_empty;
    wire       tx_irq_en    = ier[1] && thre_ip;
    assign     uart_irq     = rx_irq_en || tx_irq_en;
    assign     rx_ready     = rx_not_full;

    wire [7:0] iir_val = {fifo_en ? 2'b11 : 2'b00, 2'b00,
                          rx_irq_en ? 4'h4 :
                          tx_irq_en ? 4'h2 : 4'h1};
    localparam TX_BITS = TX_CYCLES > 1 ? $clog2(TX_CYCLES+1) : 1;
    localparam [TX_BITS-1:0] TX_RELOAD = TX_CYCLES[TX_BITS-1:0];
    reg [TX_BITS-1:0] tx_left;
    wire tx_idle = tx_left == 0;
    wire [7:0] lsr_val = {1'b0, tx_idle, tx_idle, 4'b0000, rx_not_empty};

    // Byte lane extract for writes (handles both byte sb and word sw)
    wire [7:0] wr_byte = (awaddr[1:0] == 2'd0) ? wdata[7:0]   :
                         (awaddr[1:0] == 2'd1) ? wdata[15:8]  :
                         (awaddr[1:0] == 2'd2) ? wdata[23:16] : wdata[31:24];

    reg [7:0] rd_byte;
    always @(*) begin
        case (araddr[2:0])
            3'd0: rd_byte = dlab ? dll : rx_front;
            3'd1: rd_byte = dlab ? dlm : ier;
            3'd2: rd_byte = iir_val;
            3'd3: rd_byte = lcr;
            3'd4: rd_byte = mcr;
            3'd5: rd_byte = lsr_val;
            3'd6: rd_byte = 8'hb0; // DCD, DSR, CTS
            3'd7: rd_byte = scr;
        endcase
    end

    assign arready = !rvalid;
    wire wr_ok = !bvalid && (tx_idle || dlab || awaddr[2:0] != 0);
    assign awready = wvalid && wr_ok;
    assign wready  = awvalid && wr_ok;

    wire rd_fire = arvalid && arready;
    wire wr_fire = awvalid && awready;
    wire rx_pop  = rd_fire && (araddr[2:0] == 3'd0) && !dlab && rx_not_empty;
    wire rx_push = rx_valid && rx_not_full;
    wire rx_clr  = wr_fire && (awaddr[2:0] == 3'd2) && wr_byte[1];

    always @(posedge clk) begin
        if (rst) begin
            tx_left <= 0;
            ier      <= 8'h00;
            lcr      <= 8'h03; // 8N1
            mcr      <= 8'h00;
            scr      <= 8'h00;
            dll      <= 8'h01;
            dlm      <= 8'h00;
            fifo_en  <= 1'b0;
            thre_ip  <= 1'b0;
            rx_head  <= 4'd0;
            rx_tail  <= 4'd0;
            rx_cnt   <= 5'd0;
            rvalid   <= 1'b0;
            rdata    <= 32'b0;
            rresp    <= 2'b00;
            bvalid   <= 1'b0;
            bresp    <= 2'b00;
            tx_valid <= 1'b0;
            tx_data  <= 8'h00;
        end else begin
            tx_valid <= 1'b0;

            if (!tx_idle) begin
                tx_left <= tx_left - 1'b1;
                if (tx_left == 1) thre_ip <= 1'b1;
            end

            // RX FIFO management
            if (rx_clr) begin
                rx_head <= 4'd0;
                rx_tail <= 4'd0;
                rx_cnt  <= 5'd0;
            end else begin
                if (rx_push) begin
                    rx_fifo[rx_tail] <= rx_data;
                    rx_tail          <= rx_tail + 4'd1;
                end
                if (rx_pop) begin
                    rx_head <= rx_head + 4'd1;
                end
                if (rx_push && !rx_pop)
                    rx_cnt <= rx_cnt + 5'd1;
                else if (!rx_push && rx_pop)
                    rx_cnt <= rx_cnt - 5'd1;
            end

            // AXI Read
            if (rvalid && rready)
                rvalid <= 1'b0;
            if (rd_fire) begin
                rvalid <= 1'b1;
                rdata  <= {4{rd_byte}}; // Replicated across all byte lanes for lb/lw
                rresp  <= 2'b00;
                if ((araddr[2:0] == 3'd2) && !rx_irq_en)
                    thre_ip <= 1'b0;
            end

            // AXI Write
            if (bvalid && bready)
                bvalid <= 1'b0;
            if (wr_fire) begin
                bvalid <= 1'b1;
                bresp  <= 2'b00;
                case (awaddr[2:0])
                    3'd0: begin
                        if (dlab) begin
                            dll <= wr_byte;
                        end else begin
                            tx_valid <= 1'b1;
                            tx_data  <= wr_byte;
                            tx_left  <= TX_RELOAD;
                            thre_ip  <= TX_CYCLES == 0;
                        end
                    end
                    3'd1: begin
                        if (dlab) begin
                            dlm <= wr_byte;
                        end else begin
                            ier <= wr_byte & 8'h0f;
                            if (wr_byte[1] && !ier[1] && tx_idle)
                                thre_ip <= 1'b1;
                            else if (!wr_byte[1])
                                thre_ip <= 1'b0;
                        end
                    end
                    3'd2: fifo_en <= wr_byte[0];
                    3'd3: lcr     <= wr_byte;
                    3'd4: mcr     <= wr_byte;
                    3'd7: scr     <= wr_byte;
                    default: ;
                endcase
            end
        end
    end
endmodule
