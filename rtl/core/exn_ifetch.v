module exn_ifetch #(
    parameter [31:0] RESET_PC = 32'h8000_0000
)(
    input         clk,
    input         rst,

    // Control from exn_core
    input         hold_fetch,      // pause new icache requests (irq/serial/exception)
    input         ext_redirect,    // flush queue and redirect to ext_redirect_pc
    input  [31:0] ext_redirect_pc,

    // BPU lookup (combinational on issue_pc)
    output [30:0] bpu_pred_pc_hw,
    input         bpu_pred_taken,
    input  [31:0] bpu_pred_target,

    // Word-aligned interface to exn_icache (or MMU -> exn_icache)
    output        ic_req_valid,
    input         ic_req_ready,
    output [31:0] ic_req_addr,
    input         ic_resp_valid,
    output        ic_resp_ready,
    input  [31:0] ic_resp_rdata,
    input  [1:0]  ic_resp_err,     // 00=ok, 01=page_fault, 10/11=bus_error

    // Decoded instruction stream to ID stage
    output        out_valid,
    input         out_ready,
    output [31:0] out_pc,
    output [31:0] out_inst,        // 32-bit expanded instruction
    output [31:0] out_raw_inst,    // original 32-bit or zero-extended 16-bit
    output        out_is_rvc,
    output        out_rvc_illegal,
    output        out_pred_taken,
    output [31:0] out_pred_target,
    output [1:0]  out_fault,       // 00=none, 01=page_fault, 10=bus_fault
    output [31:0] out_fault_addr,

    output        ic_pending_out,
    output [31:0] issue_pc_out
);
    // 4-halfword (64-bit) prefetch queue handles 16-bit RVC, 32-bit aligned,
    // and 32-bit unaligned word-spanning instructions at 1 inst/cycle.
    reg [15:0] q_half [0:3];
    reg [1:0]  q_err  [0:3];
    reg [2:0]  q_count;

    reg [31:0] issue_pc;
    reg [31:2] ic_pc;
    reg        first_half_skip;
    reg        ic_pending;
    reg        ic_drop;
    reg        ic_req_skip_q;

    wire [15:0] head0      = q_half[0];
    wire [15:0] head1      = q_half[1];
    wire [1:0]  err0       = q_err[0];
    wire [1:0]  err1       = q_err[1];
    wire        head_is_16 = (head0[1:0] != 2'b11);
    wire        head_err0  = (err0 != 2'b00);
    wire        head_ready = head_err0 ? (q_count >= 3'd1) :
                             head_is_16 ? (q_count >= 3'd1) : (q_count >= 3'd2);

    wire [31:0] rvc_inst32;
    wire        rvc_illegal;
    exn_rvc_dec u_rvc_dec (
        .inst16  (head0),
        .inst32  (rvc_inst32),
        .illegal (rvc_illegal)
    );

    wire has_err0      = (err0 != 2'b00);
    wire has_err1      = !has_err0 && !head_is_16 && (err1 != 2'b00);
    wire [1:0] eff_err = has_err0 ? err0 : (has_err1 ? err1 : 2'b00);

    assign bpu_pred_pc_hw  = issue_pc[31:1];
    assign out_valid       = head_ready && !ext_redirect;
    assign out_pc          = issue_pc;
    assign out_is_rvc      = !has_err0 && head_is_16;
    assign out_inst        = (eff_err != 2'b00) ? 32'h0000_0013 :
                             head_is_16         ? rvc_inst32 : {head1, head0};
    assign out_raw_inst    = head_is_16 ? {16'b0, head0} : {head1, head0};
    assign out_rvc_illegal = !has_err0 && head_is_16 && rvc_illegal;
    assign out_pred_taken  = (eff_err == 2'b00) && bpu_pred_taken;
    assign out_pred_target = bpu_pred_target;
    assign out_fault       = eff_err;
    assign out_fault_addr  = has_err1 ? (issue_pc + 32'd2) : issue_pc;
    assign ic_pending_out  = ic_pending;
    assign issue_pc_out    = issue_pc;

    wire out_fire      = out_valid && out_ready;
    wire bpu_redirect  = out_fire && out_pred_taken;
    wire any_redirect  = ext_redirect || bpu_redirect;
    wire [31:0] redir_pc = ext_redirect ? ext_redirect_pc : out_pred_target;

    wire [2:0] pop_cnt = (!out_fire || any_redirect) ? 3'd0 :
                         (head_err0 || head_is_16)   ? 3'd1 : 3'd2;
    wire [2:0] rem_cnt = q_count - pop_cnt;

    wire [2:0] resp_push_cnt = ic_req_skip_q ? 3'd1 : 3'd2;
    wire       resp_can_fit  = (rem_cnt + resp_push_cnt) <= 3'd4;
    assign ic_resp_ready     = ic_drop || any_redirect || resp_can_fit;
    wire       ic_resp_fire  = ic_resp_valid && ic_resp_ready;
    wire       ic_resp_keep  = ic_resp_fire && !ic_drop && !any_redirect;

    wire [2:0] push_cnt      = ic_resp_keep ? resp_push_cnt : 3'd0;
    wire [2:0] next_q_count  = any_redirect ? 3'd0 : (rem_cnt + push_cnt);

    wire ic_slot_free = !ic_pending || (ic_resp_fire && !ic_drop);
    wire bpu_fast_req = bpu_redirect && !ext_redirect;
    assign ic_req_valid = ic_slot_free && !ic_drop && !hold_fetch && !ext_redirect &&
                          (bpu_fast_req || (next_q_count <= 3'd2));
    assign ic_req_addr  = bpu_fast_req ? {out_pred_target[31:2], 2'b00} : {ic_pc, 2'b00};
    wire ic_accept      = ic_req_valid && ic_req_ready;

    // Shift-out + append next-state queue calculation
    reg [15:0] s_half [0:3];
    reg [1:0]  s_err  [0:3];
    reg [15:0] n_half [0:3];
    reg [1:0]  n_err  [0:3];

    integer k;
    always @(*) begin
        for (k = 0; k < 4; k = k + 1) begin
            s_half[k] = 16'b0;
            s_err[k]  = 2'b00;
        end
        case (pop_cnt)
            3'd0: begin
                s_half[0] = q_half[0]; s_err[0] = q_err[0];
                s_half[1] = q_half[1]; s_err[1] = q_err[1];
                s_half[2] = q_half[2]; s_err[2] = q_err[2];
                s_half[3] = q_half[3]; s_err[3] = q_err[3];
            end
            3'd1: begin
                s_half[0] = q_half[1]; s_err[0] = q_err[1];
                s_half[1] = q_half[2]; s_err[1] = q_err[2];
                s_half[2] = q_half[3]; s_err[2] = q_err[3];
            end
            default: begin // pop_cnt == 2
                s_half[0] = q_half[2]; s_err[0] = q_err[2];
                s_half[1] = q_half[3]; s_err[1] = q_err[3];
            end
        endcase

        for (k = 0; k < 4; k = k + 1) begin
            n_half[k] = s_half[k];
            n_err[k]  = s_err[k];
        end

        if (ic_resp_keep) begin
            if (ic_req_skip_q) begin
                n_half[rem_cnt[1:0]] = ic_resp_rdata[31:16];
                n_err[rem_cnt[1:0]]  = ic_resp_err;
            end else begin
                n_half[rem_cnt[1:0]]        = ic_resp_rdata[15:0];
                n_err[rem_cnt[1:0]]         = ic_resp_err;
                n_half[rem_cnt[1:0] + 2'd1] = ic_resp_rdata[31:16];
                n_err[rem_cnt[1:0] + 2'd1]  = ic_resp_err;
            end
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            q_count         <= 3'd0;
            issue_pc        <= RESET_PC;
            ic_pc           <= RESET_PC[31:2];
            first_half_skip <= RESET_PC[1];
            ic_pending      <= 1'b0;
            ic_drop         <= 1'b0;
            ic_req_skip_q   <= 1'b0;
            for (k = 0; k < 4; k = k + 1) begin
                q_half[k] <= 16'b0;
                q_err[k]  <= 2'b00;
            end
        end else begin
            // I-Cache request/response tracking
            if (ic_resp_fire) begin
                ic_pending <= ic_accept;
                ic_drop    <= 1'b0;
            end else if (ic_accept) begin
                ic_pending <= 1'b1;
            end

            if (any_redirect) begin
                q_count  <= 3'd0;
                issue_pc <= redir_pc;
                if (bpu_fast_req && ic_accept) begin
                    ic_req_skip_q   <= out_pred_target[1];
                    first_half_skip <= 1'b0;
                    ic_pc           <= out_pred_target[31:2] + 30'd1;
                end else begin
                    ic_pc           <= redir_pc[31:2];
                    first_half_skip <= redir_pc[1];
                    if (ic_pending && !ic_resp_fire)
                        ic_drop <= 1'b1;
                end
            end else begin
                if (ic_accept) begin
                    ic_req_skip_q   <= first_half_skip;
                    first_half_skip <= 1'b0;
                    ic_pc           <= ic_pc + 30'd1;
                end
                q_count <= next_q_count;
                for (k = 0; k < 4; k = k + 1) begin
                    q_half[k] <= n_half[k];
                    q_err[k]  <= n_err[k];
                end
                if (out_fire) begin
                    issue_pc <= issue_pc + (out_is_rvc ? 32'd2 : 32'd4);
                end
            end
        end
    end
endmodule
