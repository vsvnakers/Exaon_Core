module exn_icache #(
    parameter INDEX_BITS   = 4, // set index bits: (1<<INDEX_BITS) sets x 2 ways x 16B line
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
    output [31:0] cpu_next_word,
    output        cpu_wide,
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
    localparam SETS     = 1 << INDEX_BITS;
    localparam WORDS    = SETS * 4;
    localparam TAG_BITS = 28 - INDEX_BITS;
    localparam [1:0] IDLE = 2'd0, HIT_RESP = 2'd1, MISS_WAIT = 2'd2;

    reg [1:0]  state;
    reg [31:0] hit_data, hit_next, pending_next;
    reg        hit_wide;
    reg [1:0]  hit_resp;
    reg [31:2] pending_addr;
    reg        pending_fill;
    reg        pending_burst;
    reg        pending_way;
    reg [1:0]  beat_index, pending_error;
    reg [31:0] pending_word;

    reg [SETS-1:0]     valid0, valid1;
    reg [SETS-1:0]     lru;
    reg [TAG_BITS-1:0] tag0  [0:SETS-1];
    reg [TAG_BITS-1:0] tag1  [0:SETS-1];
    reg [31:0]         data0 [0:WORDS-1];
    reg [31:0]         data1 [0:WORDS-1];

    // Memory regions:
    //   0x0000_0000..0x0fff_ffff (except 0x0200_xxxx CLINT): cacheable on-chip RAM
    //   0x2000_0000..0x3fff_ffff: cacheable boot ROM / flash
    //   0x8000_0000..0x9fff_ffff: cacheable main memory
    //   all other regions: uncached MMIO
    function cacheable;
        input [15:0] addr_hi;
        begin
            case (addr_hi[15:12])
                4'h0: cacheable = (addr_hi[11:0] != 12'h010) &&
                                  (addr_hi[11:0] != 12'h200) &&
                                  (addr_hi[11:10] != 2'b11);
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

    wire [INDEX_BITS-1:0] req_set   = cpu_addr[INDEX_BITS+3:4];
    wire [1:0]            req_word  = cpu_addr[3:2];
    wire [TAG_BITS-1:0]   req_tag   = cpu_addr[31:INDEX_BITS+4];
    wire [INDEX_BITS+1:0] req_widx  = {req_set, req_word};

    wire [INDEX_BITS+1:0] next_widx = {req_set, req_word[1], 1'b1};
    wire hit0 = cacheable(cpu_addr[31:16]) && valid0[req_set] && (tag0[req_set] == req_tag);
    wire hit1 = cacheable(cpu_addr[31:16]) && valid1[req_set] && (tag1[req_set] == req_tag);
    wire hit  = hit0 || hit1;
    wire victim_way = !valid0[req_set] ? 1'b0 : (!valid1[req_set] ? 1'b1 : lru[req_set]);

    wire [INDEX_BITS-1:0] fill_set  = pending_addr[INDEX_BITS+3:4];
    wire [TAG_BITS-1:0]   fill_tag  = pending_addr[31:INDEX_BITS+4];
    wire [INDEX_BITS+1:0] fill_widx = {fill_set, beat_index};

    wire [INDEX_BITS-1:0] inv_set   = invalidate_addr[INDEX_BITS+3:4];
    wire [TAG_BITS-1:0]   inv_tag   = invalidate_addr[31:INDEX_BITS+4];

    wire can_accept = (state == IDLE) || ((state == HIT_RESP) && cpu_resp_ready);
    wire [31:0] miss_word = (pending_burst && (beat_index != pending_addr[3:2])) ?
                            pending_word : mem_rdata;
    wire [1:0]  miss_resp = (pending_error != 2'b00) ? pending_error : mem_resp;

    assign mem_req_valid  = can_accept && cpu_req_valid && !hit;
    assign mem_addr       = burstable(cpu_addr[31:28]) ? {cpu_addr[31:4], 4'b0} : cpu_addr;
    assign mem_len        = burstable(cpu_addr[31:28]) ? 8'd3 : 8'd0;
    assign cpu_req_ready  = can_accept && (hit || mem_req_ready);
    assign cpu_resp_valid = (state == HIT_RESP) ||
                            ((state == MISS_WAIT) && mem_resp_valid && mem_resp_last);
    assign cpu_rdata      = (state == HIT_RESP) ? hit_data : miss_word;
    // Return only aligned pairs within the same line and translation.
    // AXI refills remain four 32-bit beats. Beat 3 may bypass the fill RAM.
    wire [31:0] miss_next = pending_addr[3] ? mem_rdata : pending_next;
    wire miss_wide = pending_fill && !pending_addr[2];
    assign cpu_next_word = state == HIT_RESP ? hit_next : miss_next;
    assign cpu_wide = state == HIT_RESP ? hit_wide : miss_wide;
    assign cpu_resp       = (state == HIT_RESP) ? hit_resp : miss_resp;

    always @(posedge clk) begin
        if (rst) begin
            state         <= IDLE;
            valid0        <= {SETS{1'b0}};
            valid1        <= {SETS{1'b0}};
            lru           <= {SETS{1'b0}};
            hit_data      <= 32'b0;
            hit_next      <= 32'b0;
            hit_wide      <= 1'b0;
            pending_next  <= 32'b0;
            hit_resp      <= 2'b00;
            pending_addr  <= 30'b0;
            pending_fill  <= 1'b0;
            pending_burst <= 1'b0;
            pending_way   <= 1'b0;
            beat_index    <= 2'b0;
            pending_error <= 2'b0;
            pending_word  <= 32'b0;
            perf_hit      <= 1'b0;
            perf_miss     <= 1'b0;
        end else begin
            perf_hit  <= 1'b0;
            perf_miss <= 1'b0;

            if (cpu_req_valid && cpu_req_ready && hit) begin
                hit_wide <= !req_word[0];
                hit_next <= hit0 ? data0[next_widx] : data1[next_widx];
            end
            case (state)
                IDLE: if (cpu_req_valid && cpu_req_ready) begin
                    if (hit) begin
                        hit_data     <= hit0 ? data0[req_widx] : data1[req_widx];
                        hit_resp     <= 2'b00;
                        lru[req_set] <= hit0 ? 1'b1 : 1'b0;
                        state        <= HIT_RESP;
                        perf_hit     <= 1'b1;
                    end else begin
                        pending_addr  <= cpu_addr[31:2];
                        pending_burst <= burstable(cpu_addr[31:28]);
                        pending_fill  <= cacheable(cpu_addr[31:16]) && burstable(cpu_addr[31:28]);
                        pending_way   <= victim_way;
                        beat_index    <= 2'b0;
                        pending_error <= 2'b0;
                        state         <= MISS_WAIT;
                        perf_miss     <= 1'b1;
                    end
                end

                HIT_RESP: if (cpu_resp_ready) begin
                    if (cpu_req_valid && cpu_req_ready) begin
                        if (hit) begin
                            hit_data     <= hit0 ? data0[req_widx] : data1[req_widx];
                            hit_resp     <= 2'b00;
                            lru[req_set] <= hit0 ? 1'b1 : 1'b0;
                            state        <= HIT_RESP;
                            perf_hit     <= 1'b1;
                        end else begin
                            pending_addr  <= cpu_addr[31:2];
                            pending_burst <= burstable(cpu_addr[31:28]);
                            pending_fill  <= cacheable(cpu_addr[31:16]) && burstable(cpu_addr[31:28]);
                            pending_way   <= victim_way;
                            beat_index    <= 2'b0;
                            pending_error <= 2'b0;
                            state         <= MISS_WAIT;
                            perf_miss     <= 1'b1;
                        end
                    end else begin
                        state <= IDLE;
                    end
                end

                MISS_WAIT: if (mem_resp_valid) begin
                    if (beat_index == 2'd1) pending_next <= mem_rdata;
                    if (pending_burst && (beat_index == pending_addr[3:2]))
                        pending_word <= mem_rdata;
                    if (mem_resp != 2'b00)
                        pending_error <= mem_resp;

                    if (pending_fill && (mem_resp == 2'b00)) begin
                        if (pending_way)
                            data1[fill_widx] <= mem_rdata;
                        else
                            data0[fill_widx] <= mem_rdata;
                    end

                    if (mem_resp_last) begin
                        if (pending_fill && (pending_error == 2'b00) && (mem_resp == 2'b00)) begin
                            lru[fill_set] <= ~pending_way;
                            if (pending_way) begin
                                valid1[fill_set] <= 1'b1;
                                tag1[fill_set]   <= fill_tag;
                            end else begin
                                valid0[fill_set] <= 1'b1;
                                tag0[fill_set]   <= fill_tag;
                            end
                        end

                        if (cpu_resp_ready) begin
                            state <= IDLE;
                        end else begin
                            hit_data <= miss_word;
                            hit_next <= miss_next;
                            hit_wide <= miss_wide;
                            hit_resp <= miss_resp;
                            state    <= HIT_RESP;
                        end
                    end else begin
                        beat_index <= beat_index + 2'd1;
                    end
                end

                default: state <= IDLE;
            endcase

            if (invalidate && cacheable(invalidate_addr[31:16])) begin
                if (valid0[inv_set] && (tag0[inv_set] == inv_tag))
                    valid0[inv_set] <= 1'b0;
                if (valid1[inv_set] && (tag1[inv_set] == inv_tag))
                    valid1[inv_set] <= 1'b0;
            end

            if (flush) begin
                valid0 <= {SETS{1'b0}};
                valid1 <= {SETS{1'b0}};
            end
        end
    end
endmodule
