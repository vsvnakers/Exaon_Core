// Fixed-rate, full duplex 8N1. The paired 16550 holds THR writes for
// 10*TICKS clocks per frame. RX flags are sticky until board reset.
module exn_uart_pins #(parameter integer TICKS = 434) (
    input clk, rst_n, rx, tx_valid,
    input [7:0] tx_data,
    output tx,
    output reg rx_valid,
    output reg [7:0] rx_data,
    input rx_ready,
    output reg rx_error
);
    localparam WIDTH = $clog2(TICKS);
    localparam integer FULL = TICKS-1, HALF = TICKS/2-1;
    localparam [WIDTH-1:0] BIT_END = FULL[WIDTH-1:0];
    localparam [WIDTH-1:0] MID = HALF[WIDTH-1:0];
    reg [WIDTH-1:0] tx_count, rx_count;
    reg [9:0] frame;
    reg [3:0] phase;
    reg [7:0] shift;
    (* ASYNC_REG = "TRUE" *) reg [1:0] sync_rx;
    assign tx = frame[0];

    always @(posedge clk) begin
        if (!rst_n) begin
            frame <= 10'h3ff;
            tx_count <= 0;
        end else if (tx_valid) begin
            frame <= {1'b1,tx_data,1'b0};
            tx_count <= BIT_END;
        end else if (tx_count == 0) begin
            frame <= {1'b1,frame[9:1]};
            tx_count <= BIT_END;
        end else tx_count <= tx_count - 1'b1;
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            sync_rx <= 3;
            rx_count <= 0;
            phase <= 0;
            rx_valid <= 0;
            rx_data <= 0;
            rx_error <= 0;
            shift <= 0;
        end else begin
            sync_rx <= {sync_rx[0],rx};
            if (rx_ready) rx_valid <= 0;
            if (phase == 0) begin
                if (!sync_rx[1]) begin
                    phase <= 1;
                    rx_count <= MID;
                end
            end else if (rx_count != 0) rx_count <= rx_count - 1'b1;
            else begin
                rx_count <= BIT_END;
                phase <= phase + 1'b1;
                if (phase == 1) begin
                    if (sync_rx[1]) phase <= 0; // reject a short start pulse
                end else if (phase == 10) begin
                    phase <= 0;
                    if (!sync_rx[1] || (rx_valid && !rx_ready))
                        rx_error <= 1;
                    else begin
                        rx_data <= shift;
                        rx_valid <= 1;
                    end
                end else shift <= {sync_rx[1],shift[7:1]};
            end
        end
    end
endmodule
