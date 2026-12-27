module exn_bpu #(
    parameter INDEX_BITS = 5
)(
    input         clk,
    input         rst,
    input         flush,

    // IF-stage combinational prediction (halfword-aligned PC[31:1])
    input  [30:0] pred_pc_hw,
    output        pred_taken,
    output [31:0] pred_target,

    input  [30:0] pred2_pc_hw,
    output        pred2_taken,
    output [31:0] pred2_target,

    // EX-stage resolution and training (halfword-aligned PC[31:1] / target[31:1])
    input         upd_valid,
    input  [30:0] upd_pc_hw,
    input         upd_is_rvc,
    input         upd_is_ctrl,
    input         upd_is_cond,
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

    wire [INDEX_BITS-1:0] pred_idx = pred_pc_hw[INDEX_BITS-1:0];
    wire [TAG_BITS-1:0]   pred_tag = pred_pc_hw[30:INDEX_BITS];
    wire [INDEX_BITS-1:0] upd_idx  = upd_pc_hw[INDEX_BITS-1:0];
    wire [TAG_BITS-1:0]   upd_tag  = upd_pc_hw[30:INDEX_BITS];

    wire        btb_hit       = btb_valid[pred_idx] && (btb_tag[pred_idx] == pred_tag);
    wire [1:0]  hit_kind      = btb_kind[pred_idx];
    wire        bht_taken     = bht[pred_idx][1];
    wire        pred_is_ret   = btb_hit && (hit_kind == KIND_RET);
    wire        ras_has_entry = (ras_cnt != 3'd0) || (upd_valid && upd_is_ctrl && upd_is_call);
    wire [30:0] upd_ret_hw    = upd_pc_hw + (upd_is_rvc ? 31'd1 : 31'd2);
    wire [30:0] ras_top_hw    = (upd_valid && upd_is_ctrl && upd_is_call) ?
                                upd_ret_hw : ras[ras_tos];

    assign pred_taken  = btb_hit && ((hit_kind != KIND_COND) || bht_taken);
    assign pred_target = (pred_is_ret && ras_has_entry) ?
                         {ras_top_hw, 1'b0} : {btb_target[pred_idx], 1'b0};

    // A second combinational lookup uses the same predictor and RAS.
    wire [INDEX_BITS-1:0] idx2 = pred2_pc_hw[INDEX_BITS-1:0];
    wire hit2 = btb_valid[idx2] && btb_tag[idx2] == pred2_pc_hw[30:INDEX_BITS];
    assign pred2_taken = hit2 && (btb_kind[idx2] != KIND_COND || bht[idx2][1]);
    assign pred2_target = (hit2 && btb_kind[idx2] == KIND_RET && ras_has_entry) ?
                          {ras_top_hw, 1'b0} : {btb_target[idx2], 1'b0};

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
            for (i = 0; i < ENTRIES; i = i + 1) begin
                bht[i] <= 2'b01; // weakly not-taken
            end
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
                    bht[upd_idx] <= upd_taken ? bht_inc : bht_dec;
                    if (upd_taken) begin
                        btb_valid[upd_idx]  <= 1'b1;
                        btb_tag[upd_idx]    <= upd_tag;
                        btb_target[upd_idx] <= upd_target_hw;
                        btb_kind[upd_idx]   <= KIND_COND;
                    end
                end else begin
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
