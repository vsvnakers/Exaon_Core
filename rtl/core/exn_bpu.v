module exn_bpu #(
    parameter INDEX_BITS = 5,
    parameter ADJACENT = 0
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
    input         first_compressed,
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
    wire [INDEX_BITS-1:0] idx2 = pred2_pc_hw[INDEX_BITS-1:0] ^ pred2_pc_hw[2*INDEX_BITS-1:INDEX_BITS];
    wire [INDEX_BITS-1:0] upd_idx = upd_pc_hw[INDEX_BITS-1:0] ^ upd_pc_hw[2*INDEX_BITS-1:INDEX_BITS];
    wire [TAG_BITS-1:0] upd_tag = upd_pc_hw[INDEX_BITS+:TAG_BITS];
    wire [J_BITS-1:0] j_write = upd_pc_hw[J_BITS-1:0] ^ upd_pc_hw[J_SHIFT+:J_BITS];
    wire        ras_has_entry = (ras_cnt != 3'd0) || call_in_ex || call_pending;
    wire [30:0] upd_ret_hw    = upd_pc_hw + (upd_is_rvc ? 31'd1 : 31'd2);
    // Forward a call before its transfer handshake to predict leaf returns.
    // Only an accepted transfer mutates the stack, even during a stall.
    wire [30:0] ras_top_hw    = call_pending ? pending_link : call_in_ex ? upd_ret_hw : ras[ras_tos];

    // The second direct target is PC0 + length0 + delta2. Compress the
    // three addends into two before the carry chain. PC2 is still used for
    // the lookup and its registered instruction address.
    function [30:0] direct_target;
        input [30:0] base, delta, length;
        reg [30:0] sum;
        reg [29:0] carry;
        begin
            sum = base ^ delta ^ length;
            carry = (base[29:0] & delta[29:0]) |
                    (length[29:0] & (base[29:0] | delta[29:0]));
            direct_target = sum + {carry,1'b0};
        end
    endfunction

    // Small tagged local-history component. Train on resolved conditional
    // branches only. Cache the next direction at update time to keep the
    // history -> pattern table lookup off the fetch path.
    localparam LOCAL_BITS = 5;
    localparam LOCAL_N = 1 << LOCAL_BITS;
    reg [LOCAL_N-1:0] local_valid;
    reg [7:0] local_tag [0:LOCAL_N-1];
    reg [1:0] history [0:LOCAL_N-1];
    reg [7:0] patterns [0:LOCAL_N-1];
    reg [1:0] chooser [0:LOCAL_N-1];
    reg [LOCAL_N-1:0] local_taken;
    wire [LOCAL_BITS-1:0] lu = upd_idx[LOCAL_BITS-1:0];
    wire [LOCAL_BITS-1:0] la = pred_idx[LOCAL_BITS-1:0];
    wire [LOCAL_BITS-1:0] lb = idx2[LOCAL_BITS-1:0];
    wire base_resident = valid[upd_idx] && tag[upd_idx] == upd_tag;
    wire base_dir = base_resident ? bht[upd_idx][1] : upd_backward;
    wire [1:0] hist = history[lu];
    wire [1:0] next_hist = {hist[0],upd_taken};
    wire [1:0] old_counter = patterns[lu][{hist,1'b0}+:2];
    function [1:0] train;
        input [1:0] old;
        input outcome;
        begin
            train = outcome ? (old == 3 ? old : old + 2'd1) :
                              (old == 0 ? old : old - 2'd1);
        end
    endfunction
    wire [1:0] new_counter = train(old_counter, upd_taken);
    wire [1:0] new_choice = old_counter[1] == base_dir ? chooser[lu] :
                            train(chooser[lu], old_counter[1] == upd_taken);
    always @(posedge clk) begin
        if (rst || flush) local_valid <= 0;
        else if (upd_valid && upd_is_ctrl && upd_is_cond) begin
            if (local_valid[lu] && local_tag[lu] == upd_pc_hw[LOCAL_BITS+:8]) begin
                history[lu] <= next_hist;
                patterns[lu][{hist,1'b0}+:2] <= new_counter;
                chooser[lu] <= new_choice;
                local_taken[lu] <= next_hist == hist ? new_counter[1] :
                                   patterns[lu][{next_hist,1'b1}];
            end else if (base_dir != upd_taken) begin
                local_valid[lu] <= 1;
                local_tag[lu] <= upd_pc_hw[LOCAL_BITS+:8];
                history[lu] <= {upd_backward,upd_taken};
                patterns[lu] <= upd_backward ? 8'haa : 8'h55;
                chooser[lu] <= 1;
                local_taken[lu] <= upd_backward;
            end
        end
    end

    // Decode direct jumps even on a cold BTB. For conditional misses use
    // backward-taken / forward-not-taken until a target has been learned.
    function [32:0] predict;
        input [31:0] inst;
        input [30:0] pc, length;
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
                           direct_target(pc, delta, length), 1'b0};
        end
    endfunction
    wire [J_BITS-1:0] j1 = pred_pc_hw[J_BITS-1:0] ^ pred_pc_hw[J_SHIFT+:J_BITS];
    wire [J_BITS-1:0] j2 = pred2_pc_hw[J_BITS-1:0] ^ pred2_pc_hw[J_SHIFT+:J_BITS];
    wire hit1 = valid[pred_idx] && tag[pred_idx] == pred_pc_hw[INDEX_BITS+:TAG_BITS];
    wire hit2 = valid[idx2] && tag[idx2] == pred2_pc_hw[INDEX_BITS+:TAG_BITS];
    wire j_hit1 = jump_valid[j1] && jump_tag[j1] == pred_pc_hw[30:J_BITS];
    wire j_hit2 = jump_valid[j2] && jump_tag[j2] == pred2_pc_hw[30:J_BITS];
    wire use_a = local_valid[la] && local_tag[la] == pred_pc_hw[LOCAL_BITS+:8] && chooser[la][1];
    wire use_b = local_valid[lb] && local_tag[lb] == pred2_pc_hw[LOCAL_BITS+:8] && chooser[lb][1];
    wire [30:0] first_len = first_compressed ? 31'd1 : 31'd2;
    wire [32:0] prediction = predict(pred_inst, pred_pc_hw, 31'd0, hit1 || use_a,
        use_a ? local_taken[la] : bht[pred_idx][1], j_hit1, jump_target[j1], ras_has_entry, ras_top_hw);
    wire [32:0] prediction2 = predict(pred2_inst, ADJACENT != 0 ? pred_pc_hw : pred2_pc_hw,
        ADJACENT != 0 ? first_len : 31'd0, hit2 || use_b,
        use_b ? local_taken[lb] : bht[idx2][1], j_hit2, jump_target[j2], ras_has_entry, ras_top_hw);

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
                if (base_resident)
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
