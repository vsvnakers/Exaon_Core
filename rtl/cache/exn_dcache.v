module exn_dcache #(
    parameter SET_BITS = 4
)(
    input         clk,
    input         rst,

    // A pipelined LSU hit reserves next cycle's fast_data. PTW and
    // atomic reads use the ordinary registered response instead.
    input         fast_load,
    output        fast_hit,
    output        tail_error,
    output [31:0] fast_data,
    input         cpu_req_valid,
    output        cpu_req_ready,
    input         cpu_write,
    input  [31:0] cpu_addr,
    input  [2:0]  cpu_size,
    input  [31:0] cpu_wdata,
    input  [3:0]  cpu_wstrb,
    output        cpu_resp_valid,
    output [31:0] cpu_rdata,
    output [1:0]  cpu_resp,

    // Clean/flush dirty lines for FENCE / FENCE.I
    input         flush_req,
    input         invalidate_clean,
    output reg    flush_done,

    // Memory read channel (4-beat burst refill or 1-beat uncached read)
    output        mem_rd_req_valid,
    input         mem_rd_req_ready,
    output [31:0] mem_rd_addr,
    output [7:0]  mem_rd_len,
    output [2:0]  mem_rd_size,
    input         mem_rd_resp_valid,
    input         mem_rd_resp_last,
    input  [31:0] mem_rd_rdata,
    input  [1:0]  mem_rd_resp,

    // Memory write channel (4-beat burst writeback or 1-beat uncached write)
    output        mem_wr_req_valid,
    input         mem_wr_req_ready,
    output [31:0] mem_wr_addr,
    output [7:0]  mem_wr_len,
    output [2:0]  mem_wr_size,
    output        mem_wr_wvalid,
    input         mem_wr_wready,
    output [31:0] mem_wr_wdata,
    output [3:0]  mem_wr_wstrb,
    output        mem_wr_wlast,
    input         mem_wr_bvalid,
    input  [1:0]  mem_wr_bresp,

    // Performance event pulses
    output reg    perf_hit,
    output reg    perf_miss
);
    localparam SETS     = 1 << SET_BITS;
    localparam TAG_BITS = 28 - SET_BITS;

    localparam [3:0] S_IDLE       = 4'd0,
                     S_WB_REQ     = 4'd1,
                     S_WB_DATA    = 4'd2,
                     S_WB_RESP    = 4'd3,
                     S_REFILL_REQ = 4'd4,
                     S_REFILL_DAT = 4'd5,
                     S_UC_RD_REQ  = 4'd6,
                     S_UC_RD_DAT  = 4'd7,
                     S_UC_WR_REQ  = 4'd8,
                     S_UC_WR_DAT  = 4'd9,
                     S_UC_WR_RESP = 4'd10,
                     S_RESP       = 4'd11,
                     S_FLUSH_SCAN = 4'd12,
                     S_READ_HIT   = 4'd13,
                     S_TAIL       = 4'd14;

    reg [3:0] state;

    reg [SETS-1:0]     valid0, valid1;
    reg [SETS-1:0]     dirty0, dirty1;
    reg [SETS-1:0]     lru;
    reg [TAG_BITS-1:0] tag0  [0:SETS-1];
    reg [TAG_BITS-1:0] tag1  [0:SETS-1];
    reg                read_way;

    // One MSHR. Keep ownership of the victim until the last beat, even
    // after returning a normal load. PTW, LR/SC, AMO and stores serialize.
    reg p_early;
    // Pending transaction context
    reg [31:0]         p_addr;
    reg                p_write;
    reg [2:0]          p_size;
    reg [31:0]         p_wdata;
    reg [3:0]          p_wstrb;
    reg                p_way;
    reg [SET_BITS-1:0] p_set;
    reg [1:0]          p_word;
    reg [TAG_BITS-1:0] p_tag;
    reg [TAG_BITS-1:0] wb_tag;
    reg                wb_for_flush;
    reg [1:0]          beat;
    reg [31:0]         miss_rdata;
    reg [1:0]          miss_resp;
    reg [SET_BITS:0]   flush_ptr;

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

    function [31:0] merge_word;
        input [31:0] old_word;
        input [31:0] new_word;
        input [3:0]  strb;
        begin
            merge_word = {
                strb[3] ? new_word[31:24] : old_word[31:24],
                strb[2] ? new_word[23:16] : old_word[23:16],
                strb[1] ? new_word[15:8]  : old_word[15:8],
                strb[0] ? new_word[7:0]   : old_word[7:0]
            };
        end
    endfunction

    wire [SET_BITS-1:0] req_set       = cpu_addr[SET_BITS+3:4];
    wire [1:0]          req_word      = cpu_addr[3:2];
    wire [TAG_BITS-1:0] req_tag       = cpu_addr[31:SET_BITS+4];
    wire [SET_BITS+1:0] req_widx      = {req_set, req_word};
    wire                req_cacheable = cacheable(cpu_addr[31:16]);

    wire hit0 = req_cacheable && valid0[req_set] && (tag0[req_set] == req_tag);
    wire hit1 = req_cacheable && valid1[req_set] && (tag1[req_set] == req_tag);
    wire hit  = hit0 || hit1;

    wire        victim_way = !valid0[req_set] ? 1'b0 :
                             (!valid1[req_set] ? 1'b1 : lru[req_set]);
    wire        victim_dirty = victim_way ? (valid1[req_set] && dirty1[req_set]) :
                                            (valid0[req_set] && dirty0[req_set]);

    wire [31:0]         refill_word = (p_write && (beat == p_word)) ?
                                      merge_word(mem_rd_rdata, p_wdata, p_wstrb) :
                                      mem_rd_rdata;

    // Prime beat zero with AW. Only advance the bank on an accepted W,
    // keeping its output stable across any downstream stalls.
    wire access = cpu_req_valid && cpu_req_ready && hit;
    wire tail = state == S_TAIL;
    wire filling = (state == S_REFILL_DAT || tail) && mem_rd_resp_valid;
    wire clean_beat = filling && miss_resp == 0 && mem_rd_resp == 0;
    wire restart = state == S_REFILL_DAT && p_early && clean_beat &&
                   beat == p_word && !mem_rd_resp_last;
    // A following load can join the in-flight line on its returning beat,
    // or read the other single-port bank. Never read a partial victim.
    wire join_beat = tail && clean_beat && cpu_addr[31:4] == p_addr[31:4] &&
                     req_word == beat;
    wire under_hit = tail && (p_way ? hit0 : hit1);
    assign tail_error = tail && mem_rd_resp_valid && mem_rd_resp != 0;
    wire prime = state == S_WB_REQ && mem_wr_req_ready;
    wire advance = state == S_WB_DATA && mem_wr_wready && beat != 3;
    wire [SET_BITS+1:0] saved_index = prime ? {p_set,2'd0} :
                                advance ? {p_set,beat + 2'd1} :
                                {p_set,beat};
    wire [31:0] bank_data [0:1];
    genvar way;
    generate for (way=0;way<2;way=way+1) begin : ways
        wire select_way = access && (way == 0 ? hit0 : hit1);
        wire select_saved = (filling || prime || advance) && p_way == way;
        exn_data_bank #(.ADDR_BITS(SET_BITS+2)) bank(
            .clk(clk), .en(select_way || select_saved), .addr(select_saved ? saved_index : req_widx),
            .we(filling && select_saved ? 4'hf : select_way && cpu_write ? cpu_wstrb : 4'h0),
            .wdata(filling ? refill_word : cpu_wdata), .rdata(bank_data[way]));
    end endgenerate
    wire [31:0] wb_word = bank_data[p_way];
    assign fast_hit = access && !cpu_write && fast_load;
    assign fast_data = bank_data[read_way];

    wire                flush_way   = flush_ptr[SET_BITS];
    wire [SET_BITS-1:0] flush_set   = flush_ptr[SET_BITS-1:0];
    wire                flush_dirty = flush_way ? (valid1[flush_set] && dirty1[flush_set]) :
                                                  (valid0[flush_set] && dirty0[flush_set]);
    wire                flush_last  = (flush_ptr == {1'b1, {SET_BITS{1'b1}}});

    // Blocking accesses retire on the last refill beat. Preserve earlier
    // errors and bypass the final word only when it is the requested word.
    // Uncached transfers retain the registered S_RESP path.
    wire refill_done = state == S_REFILL_DAT && mem_rd_resp_valid && mem_rd_resp_last;
    wire [31:0] refill_result = beat == p_word ? mem_rd_rdata : miss_rdata;
    wire [1:0] refill_status = mem_rd_resp != 0 ? mem_rd_resp : miss_resp;

    // CPU handshake
    assign cpu_req_ready  = !flush_req && (state == S_IDLE ||
                            (fast_load && !cpu_write && (under_hit || join_beat)));
    wire merged = cpu_req_valid && cpu_req_ready && join_beat;
    assign cpu_resp_valid = (access && cpu_write) || (state == S_READ_HIT) ||
                            (state == S_RESP) || refill_done || restart || merged;
    assign cpu_rdata      = (restart || merged) ? mem_rd_rdata : refill_done ? refill_result :
                            (state == S_RESP) ? miss_rdata : fast_data;
    assign cpu_resp       = refill_done ? refill_status :
                            (state == S_RESP) ? miss_resp : 2'b00;

    // Memory read handshake
    assign mem_rd_req_valid = (state == S_REFILL_REQ) || (state == S_UC_RD_REQ);
    assign mem_rd_addr      = (state == S_REFILL_REQ) ? {p_tag, p_set, 4'b0000} : p_addr;
    assign mem_rd_len       = (state == S_REFILL_REQ) ? 8'd3 : 8'd0;
    assign mem_rd_size      = (state == S_REFILL_REQ) ? 3'd2 : p_size;

    // Memory write handshake
    assign mem_wr_req_valid = (state == S_WB_REQ) || (state == S_UC_WR_REQ);
    assign mem_wr_addr      = (state == S_WB_REQ) ? {wb_tag, p_set, 4'b0000} : p_addr;
    assign mem_wr_len       = (state == S_WB_REQ) ? 8'd3 : 8'd0;
    assign mem_wr_size      = (state == S_WB_REQ) ? 3'd2 : p_size;
    assign mem_wr_wvalid    = (state == S_WB_DATA) || (state == S_UC_WR_DAT);
    assign mem_wr_wdata     = (state == S_WB_DATA) ? wb_word : p_wdata;
    assign mem_wr_wstrb     = (state == S_WB_DATA) ? 4'b1111 : p_wstrb;
    assign mem_wr_wlast     = (state == S_WB_DATA) ? (beat == 2'd3) : 1'b1;

    always @(posedge clk) begin
        if (rst) begin
            state        <= S_IDLE;
            valid0       <= {SETS{1'b0}};
            valid1       <= {SETS{1'b0}};
            dirty0       <= {SETS{1'b0}};
            dirty1       <= {SETS{1'b0}};
            lru          <= {SETS{1'b0}};
            p_early      <= 0;
            p_addr       <= 32'b0;
            p_write      <= 1'b0;
            p_size       <= 3'd0;
            p_wdata      <= 32'b0;
            p_wstrb      <= 4'b0;
            p_way        <= 1'b0;
            p_set        <= {SET_BITS{1'b0}};
            p_word       <= 2'd0;
            p_tag        <= {TAG_BITS{1'b0}};
            wb_tag       <= {TAG_BITS{1'b0}};
            wb_for_flush <= 1'b0;
            beat         <= 2'd0;
            miss_rdata   <= 32'b0;
            miss_resp    <= 2'b00;
            flush_ptr    <= {(SET_BITS+1){1'b0}};
            flush_done   <= 1'b0;
            perf_hit     <= 1'b0;
            perf_miss    <= 1'b0;
        end else begin
            flush_done <= 1'b0;
            perf_hit   <= 1'b0;
            perf_miss  <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (flush_req) begin
                        flush_ptr <= {(SET_BITS+1){1'b0}};
                        state     <= S_FLUSH_SCAN;
                    end else if (cpu_req_valid) begin
                        if (hit) begin
                            perf_hit     <= 1'b1;
                            lru[req_set] <= hit0 ? 1'b1 : 1'b0;
                            if (cpu_write) begin
                                if (hit0) dirty0[req_set] <= 1'b1;
                                else dirty1[req_set] <= 1'b1;
                            end else begin
                                read_way <= hit1;
                                if (!fast_load) state <= S_READ_HIT;
                            end
                        end else begin
                            p_early <= fast_load && !cpu_write;
                            p_addr  <= cpu_addr;
                            p_write <= cpu_write;
                            p_size  <= cpu_size;
                            p_wdata <= cpu_wdata;
                            p_wstrb <= cpu_wstrb;
                            p_set   <= req_set;
                            p_word  <= req_word;
                            p_tag   <= req_tag;
                            miss_resp <= 2'b00;

                            if (!req_cacheable) begin
                                state <= cpu_write ? S_UC_WR_REQ : S_UC_RD_REQ;
                            end else begin
                                perf_miss    <= 1'b1;
                                p_way        <= victim_way;
                                wb_for_flush <= 1'b0;
                                if (victim_dirty) begin
                                    wb_tag <= victim_way ? tag1[req_set] : tag0[req_set];
                                    beat   <= 2'd0;
                                    state  <= S_WB_REQ;
                                end else begin
                                    state  <= S_REFILL_REQ;
                                end
                            end
                        end
                    end
                end

                S_WB_REQ: begin
                    if (mem_wr_req_ready) begin
                        beat  <= 2'd0;
                        state <= S_WB_DATA;
                    end
                end

                S_WB_DATA: begin
                    if (mem_wr_wready) begin
                        if (beat == 2'd3)
                            state <= S_WB_RESP;
                        else
                            beat <= beat + 2'd1;
                    end
                end

                S_WB_RESP: begin
                    if (mem_wr_bvalid) begin
                        if (mem_wr_bresp == 2'b00) begin
                            if (p_way) dirty1[p_set] <= 1'b0;
                            else dirty0[p_set] <= 1'b0;
                        end

                        if (wb_for_flush) begin
                            if (flush_last) begin
                                flush_done <= 1'b1;
                                state      <= S_IDLE;
                            end else begin
                                flush_ptr <= flush_ptr + {{SET_BITS{1'b0}}, 1'b1};
                                state     <= S_FLUSH_SCAN;
                            end
                        end else if (mem_wr_bresp != 2'b00) begin
                            miss_resp <= mem_wr_bresp;
                            state     <= S_RESP;
                        end else begin
                            state <= S_REFILL_REQ;
                        end
                    end
                end

                S_REFILL_REQ: begin
                    if (mem_rd_req_ready) begin
                        beat      <= 2'd0;
                        miss_resp <= 2'b00;
                        state     <= S_REFILL_DAT;
                    end
                end

                S_REFILL_DAT, S_TAIL: begin
                    if (restart) state <= S_TAIL;
                    if (access || merged) begin
                        perf_hit <= 1;
                        if (access) begin
                            read_way <= hit1;
                            lru[req_set] <= hit0;
                        end
                    end
                    if (mem_rd_resp_valid) begin
                        if (mem_rd_resp != 2'b00)
                            miss_resp <= mem_rd_resp;
                        if (beat == p_word)
                            miss_rdata <= mem_rd_rdata;

                        if (mem_rd_resp_last) begin
                            if ((miss_resp == 2'b00) && (mem_rd_resp == 2'b00)) begin
                                lru[p_set] <= ~p_way;
                                if (p_way) begin
                                    valid1[p_set] <= 1'b1;
                                    dirty1[p_set] <= p_write;
                                    tag1[p_set]   <= p_tag;
                                end else begin
                                    valid0[p_set] <= 1'b1;
                                    dirty0[p_set] <= p_write;
                                    tag0[p_set]   <= p_tag;
                                end
                            end else begin
                                // The failed burst already overwrote part of the victim.
                                if (p_way) valid1[p_set] <= 1'b0;
                                else valid0[p_set] <= 1'b0;
                            end
                            state <= S_IDLE;
                        end else begin
                            beat <= beat + 2'd1;
                        end
                    end
                end

                S_UC_RD_REQ: begin
                    if (mem_rd_req_ready)
                        state <= S_UC_RD_DAT;
                end

                S_UC_RD_DAT: begin
                    if (mem_rd_resp_valid) begin
                        miss_rdata <= mem_rd_rdata;
                        miss_resp  <= mem_rd_resp;
                        state      <= S_RESP;
                    end
                end

                S_UC_WR_REQ: begin
                    if (mem_wr_req_ready)
                        state <= S_UC_WR_DAT;
                end

                S_UC_WR_DAT: begin
                    if (mem_wr_wready)
                        state <= S_UC_WR_RESP;
                end

                S_UC_WR_RESP: begin
                    if (mem_wr_bvalid) begin
                        miss_resp <= mem_wr_bresp;
                        state     <= S_RESP;
                    end
                end

                S_READ_HIT, S_RESP: begin
                    state <= S_IDLE;
                end

                S_FLUSH_SCAN: begin
                    if (flush_dirty) begin
                        p_way        <= flush_way;
                        p_set        <= flush_set;
                        wb_tag       <= flush_way ? tag1[flush_set] : tag0[flush_set];
                        wb_for_flush <= 1'b1;
                        beat         <= 2'd0;
                        state        <= S_WB_REQ;
                    end else if (flush_last) begin
                        flush_done <= 1'b1;
                        state      <= S_IDLE;
                    end else begin
                        flush_ptr <= flush_ptr + {{SET_BITS{1'b0}}, 1'b1};
                    end
                end

                default: state <= S_IDLE;
            endcase
            // FENCE.I retires only after the writeback walk. Never evict a
            // line whose writeback failed or permit a stale clean DMA hit.
            if (invalidate_clean) begin
                valid0 <= valid0 & dirty0;
                valid1 <= valid1 & dirty1;
            end
        end
    end
endmodule
