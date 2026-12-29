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
    // Conditional targets come from the instruction. A short tag guards
    // direction counters against aliasing. Indirect jumps keep full PC tags.
    localparam TAG_BITS = 5;
    localparam J_BITS = 5;
    // Preserve the low five bits of the P1 XOR index for indirect jumps.
    localparam J_SHIFT = 7;
    reg [ENTRIES-1:0] valid;
    reg [TAG_BITS-1:0] tag [0:ENTRIES-1];
    reg [1:0] bht [0:ENTRIES-1];
    reg [(1<<J_BITS)-1:0] jump_valid;
    reg [30-J_BITS:0] jump_tag [0:(1<<J_BITS)-1];
    reg [30:0] jump_target [0:(1<<J_BITS)-1];

    // 4-entry Return Address Stack (non-speculative EX-stage push/pop)
    reg [30:0] ras     [0:3];
    reg [1:0]  ras_tos;
    reg [2:0]  ras_cnt;

    wire [INDEX_BITS-1:0] pred_idx = pred_pc_hw[INDEX_BITS-1:0] ^ pred_pc_hw[2*INDEX_BITS-1:INDEX_BITS];
    wire [INDEX_BITS-1:0] upd_idx = upd_pc_hw[INDEX_BITS-1:0] ^ upd_pc_hw[2*INDEX_BITS-1:INDEX_BITS];
    wire [TAG_BITS-1:0] upd_tag = upd_pc_hw[INDEX_BITS+:TAG_BITS];
    wire [J_BITS-1:0] j_write = upd_pc_hw[J_BITS-1:0] ^ upd_pc_hw[J_SHIFT+:J_BITS];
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
        input jump_hit;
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
            else if (inst[6:0] == 7'h67)
                predict = {jump_hit, target, 1'b0};
            else
                predict = {inst[6:0] == 7'h6f ||
                           (inst[6:0] == 7'h63 && (hit ? taken : inst[31])),
                           pc + delta, 1'b0};
        end
    endfunction
    wire [INDEX_BITS-1:0] idx2 = pred2_pc_hw[INDEX_BITS-1:0] ^ pred2_pc_hw[2*INDEX_BITS-1:INDEX_BITS];
    wire [J_BITS-1:0] j1 = pred_pc_hw[J_BITS-1:0] ^ pred_pc_hw[J_SHIFT+:J_BITS];
    wire [J_BITS-1:0] j2 = pred2_pc_hw[J_BITS-1:0] ^ pred2_pc_hw[J_SHIFT+:J_BITS];
    wire hit1 = valid[pred_idx] && tag[pred_idx] == pred_pc_hw[INDEX_BITS+:TAG_BITS];
    wire hit2 = valid[idx2] && tag[idx2] == pred2_pc_hw[INDEX_BITS+:TAG_BITS];
    wire j_hit1 = jump_valid[j1] && jump_tag[j1] == pred_pc_hw[30:J_BITS];
    wire j_hit2 = jump_valid[j2] && jump_tag[j2] == pred2_pc_hw[30:J_BITS];
    wire [32:0] prediction = predict(pred_inst, pred_pc_hw, hit1,
        bht[pred_idx][1], j_hit1, jump_target[j1], ras_has_entry, ras_top_hw);
    wire [32:0] prediction2 = predict(pred2_inst, pred2_pc_hw, hit2,
        bht[idx2][1], j_hit2, jump_target[j2], ras_has_entry, ras_top_hw);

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
            valid <= {ENTRIES{1'b0}};
            jump_valid <= 0;
            ras_tos   <= 2'd0;
            ras_cnt   <= 3'd0;
            // Conditional allocation initializes its counter before use.
            // Invalid entries always use the static prediction.
            for (i = 0; i < 4; i = i + 1) begin
                ras[i] <= 31'b0;
            end
        end else if (flush) begin
            valid <= {ENTRIES{1'b0}};
            jump_valid <= 0;
            ras_tos   <= 2'd0;
            ras_cnt   <= 3'd0;
        end else if (upd_valid && upd_is_ctrl) begin
            if (upd_is_cond) begin
                if (valid[upd_idx] && tag[upd_idx] == upd_tag)
                    bht[upd_idx] <= upd_taken ? bht_inc : bht_dec;
                else if (upd_taken != upd_backward) begin
                    bht[upd_idx] <= upd_taken ? 2'b10 : 2'b01;
                    valid[upd_idx] <= 1'b1;
                    tag[upd_idx] <= upd_tag;
                end
            end else if (!upd_direct) begin
                jump_valid[j_write] <= 1'b1;
                jump_tag[j_write] <= upd_pc_hw[30:J_BITS];
                jump_target[j_write] <= upd_target_hw;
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
endmodule
