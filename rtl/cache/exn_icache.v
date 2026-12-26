module exn_icache #(
    parameter INDEX_BITS   = 4,
    parameter BURST_ENABLE = 0
)(
    input         clk,
    input         rst,
    input         cpu_req_valid,
    output        cpu_req_ready,
    input  [31:0] cpu_addr,
    output        cpu_resp_valid,
    input         cpu_resp_ready,
    output [31:0] cpu_rdata,
    output [1:0]  cpu_resp,
    output        mem_req_valid,
    input         mem_req_ready,
    output [31:0] mem_addr,
    output [7:0]  mem_len,
    input         mem_resp_valid,
    input         mem_resp_last,
    input  [31:0] mem_rdata,
    input  [1:0]  mem_resp,
    input         flush,
    input         invalidate,
    /* verilator lint_off UNUSEDSIGNAL */
    input  [31:0] invalidate_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    output reg    perf_hit,
    output reg    perf_miss
);
    localparam LINES = 1 << INDEX_BITS;
    localparam [1:0] IDLE = 2'd0, HIT_RESP = 2'd1, MISS_WAIT = 2'd2;

    reg [1:0]  state;
    reg [31:0] hit_data;
    reg [1:0]  hit_resp;
    reg [31:2] pending_addr;
    reg        pending_cacheable;
    reg        pending_burst;
    reg [1:0]  beat_index, pending_error;
    reg [31:0] pending_word;
    reg [LINES-1:0] valid;
    reg [31:INDEX_BITS+2] tags [0:LINES-1];
    reg [31:0] data [0:LINES-1];

    // Memory regions:
    //   0x0000_0000..0x0fff_ffff (except 0x0200_xxxx CLINT): cacheable on-chip RAM
    //   0x2000_0000..0x3fff_ffff: cacheable boot ROM / flash
    //   0x8000_0000..0x9fff_ffff: cacheable main memory
    //   all other regions: uncached MMIO
    function cacheable;
        input [15:0] addr_hi;
        begin
            case (addr_hi[15:12])
                4'h0: cacheable = (addr_hi[11:0] != 12'h200);
                4'h2, 4'h3, 4'h8, 4'h9: cacheable = 1'b1;
                default: cacheable = 1'b0;
            endcase
        end
    endfunction

    function burstable;
        input [3:0] addr_top;
        begin
            burstable = (BURST_ENABLE != 0) && (addr_top == 4'h8);
        end
    endfunction

    wire [INDEX_BITS-1:0] req_index = cpu_addr[INDEX_BITS+1:2];
    wire hit = cacheable(cpu_addr[31:16]) && valid[req_index] &&
               (tags[req_index] == cpu_addr[31:INDEX_BITS+2]);
    wire [31:2] fill_word_addr = pending_burst ?
        {pending_addr[31:4], beat_index} : pending_addr[31:2];
    wire [INDEX_BITS-1:0] fill_index = fill_word_addr[INDEX_BITS+1:2];
    wire [INDEX_BITS-1:0] invalid_index = invalidate_addr[INDEX_BITS+1:2];
    wire fill = (state == MISS_WAIT) && mem_resp_valid &&
                pending_cacheable && (mem_resp == 2'b00);

    genvar row;
    generate
        for (row = 0; row < LINES; row = row + 1) begin : cache_rows
            always @(posedge clk) begin
                if (!rst && fill && (fill_index == row[INDEX_BITS-1:0])) begin
                    data[row] <= mem_rdata;
                    tags[row] <= fill_word_addr[31:INDEX_BITS+2];
                end
            end
        end
    endgenerate

    wire can_accept = (state == IDLE) || ((state == HIT_RESP) && cpu_resp_ready);
    wire [31:0] miss_word = (pending_burst && (beat_index != pending_addr[3:2])) ?
                            pending_word : mem_rdata;
    wire [1:0]  miss_resp = (pending_error != 2'b00) ? pending_error : mem_resp;

    assign mem_req_valid = can_accept && cpu_req_valid && !hit;
    assign mem_addr      = burstable(cpu_addr[31:28]) ? {cpu_addr[31:4], 4'b0} : cpu_addr;
    assign mem_len       = burstable(cpu_addr[31:28]) ? 8'd3 : 8'd0;
    assign cpu_req_ready = can_accept && (hit || mem_req_ready);
    assign cpu_resp_valid = (state == HIT_RESP) ||
                            ((state == MISS_WAIT) && mem_resp_valid && mem_resp_last);
    assign cpu_rdata = (state == HIT_RESP) ? hit_data : miss_word;
    assign cpu_resp  = (state == HIT_RESP) ? hit_resp : miss_resp;

    always @(posedge clk) begin
        if (rst) begin
            state             <= IDLE;
            valid             <= {LINES{1'b0}};
            hit_data          <= 32'b0;
            hit_resp          <= 2'b00;
            pending_addr      <= 30'b0;
            pending_cacheable <= 1'b0;
            pending_burst     <= 1'b0;
            beat_index        <= 2'b0;
            pending_error     <= 2'b0;
            pending_word      <= 32'b0;
            perf_hit          <= 1'b0;
            perf_miss         <= 1'b0;
        end else begin
            perf_hit  <= 1'b0;
            perf_miss <= 1'b0;
            case (state)
                IDLE: if (cpu_req_valid && cpu_req_ready) begin
                    if (hit) begin
                        hit_data <= data[req_index];
                        hit_resp <= 2'b00;
                        state    <= HIT_RESP;
                        perf_hit <= 1'b1;
                    end else begin
                        pending_addr      <= cpu_addr[31:2];
                        pending_cacheable <= cacheable(cpu_addr[31:16]);
                        pending_burst     <= burstable(cpu_addr[31:28]);
                        beat_index        <= 2'b0;
                        pending_error     <= 2'b0;
                        state             <= MISS_WAIT;
                        perf_miss         <= 1'b1;
                    end
                end
                HIT_RESP: if (cpu_resp_ready) begin
                    if (cpu_req_valid && cpu_req_ready) begin
                        if (hit) begin
                            hit_data <= data[req_index];
                            hit_resp <= 2'b00;
                            state    <= HIT_RESP;
                            perf_hit <= 1'b1;
                        end else begin
                            pending_addr      <= cpu_addr[31:2];
                            pending_cacheable <= cacheable(cpu_addr[31:16]);
                            pending_burst     <= burstable(cpu_addr[31:28]);
                            beat_index        <= 2'b0;
                            pending_error     <= 2'b0;
                            state             <= MISS_WAIT;
                            perf_miss         <= 1'b1;
                        end
                    end else begin
                        state <= IDLE;
                    end
                end
                MISS_WAIT: if (mem_resp_valid) begin
                    if (pending_burst && (beat_index == pending_addr[3:2]))
                        pending_word <= mem_rdata;
                    if (mem_resp != 2'b00)
                        pending_error <= mem_resp;
                    if (pending_cacheable && (mem_resp == 2'b00))
                        valid[fill_index] <= 1'b1;
                    if (mem_resp_last) begin
                        if (cpu_resp_ready) begin
                            state <= IDLE;
                        end else begin
                            hit_data <= miss_word;
                            hit_resp <= miss_resp;
                            state    <= HIT_RESP;
                        end
                    end else begin
                        beat_index <= beat_index + 2'd1;
                    end
                end
                default: state <= IDLE;
            endcase

            if (invalidate && cacheable(invalidate_addr[31:16]) &&
                valid[invalid_index] &&
                (tags[invalid_index] == invalidate_addr[31:INDEX_BITS+2]))
                valid[invalid_index] <= 1'b0;

            if (flush)
                valid <= {LINES{1'b0}};
        end
    end
endmodule
