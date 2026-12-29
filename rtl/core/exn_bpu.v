module exn_bpu #(
    parameter INDEX_BITS = 5
)(
    input         clk,
    input         rst,
    input         flush,

    // IF-stage combinational prediction (halfword-aligned PC[31:1])
    input  [31:0] pred_inst,
    input  [31:0] pred2_inst,
    input  [30:0] pred_pc_hw,
    output        pred_taken,
    output [31:0] pred_target,

    input  [30:0] pred2_pc_hw,
    output        pred2_taken,
    output [31:0] pred2_target,

    // EX-stage resolution and training (halfword-aligned PC[31:1] / target[31:1])
    input         upd_valid,
    input         call_in_ex,
    input         call_pending,
    input  [30:0] pending_link,
    input  [30:0] upd_pc_hw,
    input         upd_is_rvc,
    input         upd_is_ctrl,
    input         upd_is_cond,
    input         upd_direct,   // JAL has an exact decoded target
    input         upd_backward, // sign bit of the resolved branch displacement
    input         upd_is_call,
    input         upd_is_ret,
    input         upd_taken,
    input  [30:0] upd_target_hw
);
    localparam ENTRIES  = 1 << INDEX_BITS;
    localparam TAG_BITS = 31 - INDEX_BITS;

    localparam [1:0] KIND_COND   = 2'b00;
    localparam [1:0] KIND_UNCOND = 2'b01;
    localparam [1:0] KIND_RET    = 2'b10;

    reg [ENTRIES-1:0]  btb_valid;
    reg [TAG_BITS-1:0] btb_tag    [0:ENTRIES-1];
    reg [30:0]         btb_target [0:ENTRIES-1];
    reg [1:0]          btb_kind   [0:ENTRIES-1];
    reg [1:0]          bht        [0:ENTRIES-1];

    // 4-entry Return Address Stack (non-speculative EX-stage push/pop)
    reg [30:0] ras     [0:3];
    reg [1:0]  ras_tos;
    reg [2:0]  ras_cnt;

    wire [INDEX_BITS-1:0] pred_idx = pred_pc_hw[INDEX_BITS-1:0] ^ pred_pc_hw[2*INDEX_BITS-1:INDEX_BITS];
    wire [TAG_BITS-1:0]   pred_tag = pred_pc_hw[30:INDEX_BITS];
    wire [INDEX_BITS-1:0] upd_idx  = upd_pc_hw[INDEX_BITS-1:0] ^ upd_pc_hw[2*INDEX_BITS-1:INDEX_BITS];
    wire [TAG_BITS-1:0]   upd_tag  = upd_pc_hw[30:INDEX_BITS];

    wire        btb_hit       = btb_valid[pred_idx] && (btb_tag[pred_idx] == pred_tag);
    wire [1:0]  hit_kind      = btb_kind[pred_idx];
    wire        ras_has_entry = (ras_cnt != 3'd0) || call_in_ex || call_pending;
    wire [30:0] upd_ret_hw    = upd_pc_hw + (upd_is_rvc ? 31'd1 : 31'd2);
    // Forward a call before its transfer handshake to predict leaf returns.
    // Only an accepted transfer mutates the stack, even during a stall.
    wire [30:0] ras_top_hw    = call_pending ? pending_link : call_in_ex ? upd_ret_hw : ras[ras_tos];

    // Decode direct jumps even on a cold BTB. For conditional misses use
    // backward-taken / forward-not-taken until a target has been learned.
    function [32:0] predict;
        input [31:0] inst;
        input [30:0] pc;
        input hit, taken;
        input [1:0] kind;
        input [30:0] target;
        input has_ras;
        input [30:0] top;
        reg [30:0] delta;
        reg ret;
        begin
            delta = inst[6:0] == 7'h6f ?
                    {{11{inst[31]}},inst[31],inst[19:12],inst[20],inst[30:21]} :
                    {{19{inst[31]}},inst[31],inst[7],inst[30:25],inst[11:8]};
            ret = inst[6:0] == 7'h67 && inst[11:7] == 0 &&
                  (inst[19:15] == 1 || inst[19:15] == 5) && inst[31:20] == 0;
            if (ret && has_ras)
                predict = {1'b1, top, 1'b0};
            else if (hit)
                predict = {kind != KIND_COND || taken, target, 1'b0};
            else
                predict = {inst[6:0] == 7'h6f || (inst[6:0] == 7'h63 && inst[31]),
                           pc + delta, 1'b0};
        end
    endfunction
    wire [INDEX_BITS-1:0] idx2 = pred2_pc_hw[INDEX_BITS-1:0] ^ pred2_pc_hw[2*INDEX_BITS-1:INDEX_BITS];
    wire hit2 = btb_valid[idx2] && btb_tag[idx2] == pred2_pc_hw[30:INDEX_BITS];
    // Materialize each function result before splitting it (Verilator 5.020 SIDEEFFECT).
    wire [32:0] prediction = predict(pred_inst, pred_pc_hw, btb_hit,
        bht[pred_idx][1], hit_kind, btb_target[pred_idx], ras_has_entry, ras_top_hw);
    wire [32:0] prediction2 = predict(pred2_inst, pred2_pc_hw, hit2,
        bht[idx2][1], btb_kind[idx2], btb_target[idx2], ras_has_entry, ras_top_hw);

    assign {pred_taken, pred_target} = prediction;
    assign {pred2_taken, pred2_target} = prediction2;

    wire [1:0] ras_next_tos = ras_tos + 2'd1;
    wire [1:0] ras_prev_tos = ras_tos - 2'd1;
    wire [1:0] bht_cur      = bht[upd_idx];
    wire [1:0] bht_inc      = (bht_cur == 2'b11) ? 2'b11 : (bht_cur + 2'd1);
    wire [1:0] bht_dec      = (bht_cur == 2'b00) ? 2'b00 : (bht_cur - 2'd1);

    integer i;
    always @(posedge clk) begin
        if (rst) begin
            btb_valid <= {ENTRIES{1'b0}};
            ras_tos   <= 2'd0;
            ras_cnt   <= 3'd0;
            // Conditional allocation initializes its counter before use.
            // Invalid entries always use the static prediction.
            for (i = 0; i < 4; i = i + 1) begin
                ras[i] <= 31'b0;
            end
        end else if (flush) begin
            btb_valid <= {ENTRIES{1'b0}};
            ras_tos   <= 2'd0;
            ras_cnt   <= 3'd0;
        end else if (upd_valid) begin
            if (!upd_is_ctrl) begin
                if (btb_valid[upd_idx] && (btb_tag[upd_idx] == upd_tag))
                    btb_valid[upd_idx] <= 1'b0;
            end else begin
                if (upd_is_cond) begin
                    // Only spend a BTB entry when static direction was wrong.
                    // A resident conditional keeps training even on not-taken.
                    if (btb_valid[upd_idx] && btb_tag[upd_idx] == upd_tag &&
                        btb_kind[upd_idx] == KIND_COND)
                        bht[upd_idx] <= upd_taken ? bht_inc : bht_dec;
                    else if (upd_taken != upd_backward) begin
                        bht[upd_idx] <= upd_taken ? 2'b10 : 2'b01;
                        btb_valid[upd_idx]  <= 1'b1;
                        btb_tag[upd_idx]    <= upd_tag;
                        btb_target[upd_idx] <= upd_target_hw;
                        btb_kind[upd_idx]   <= KIND_COND;
                    end
                end else if (!upd_direct) begin
                    btb_valid[upd_idx]  <= 1'b1;
                    btb_tag[upd_idx]    <= upd_tag;
                    btb_target[upd_idx] <= upd_target_hw;
                    btb_kind[upd_idx]   <= upd_is_ret ? KIND_RET : KIND_UNCOND;
                end

                if (upd_is_call) begin
                    ras_tos           <= ras_next_tos;
                    ras[ras_next_tos] <= upd_ret_hw;
                    if (ras_cnt < 3'd4)
                        ras_cnt <= ras_cnt + 3'd1;
                end else if (upd_is_ret && (ras_cnt != 3'd0)) begin
                    ras_tos <= ras_prev_tos;
                    ras_cnt <= ras_cnt - 3'd1;
                end
            end
        end
    end
endmodule
