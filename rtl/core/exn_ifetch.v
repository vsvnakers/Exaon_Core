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

    output [30:0] bpu2_pc_hw,
    input         bpu2_taken,
    input  [31:0] bpu2_target,
    input  [31:0] ic_next_word,
    input         ic_wide,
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

    input         out2_ready,
    output        out2_valid,
    output [31:0] out2_inst,
    output [31:0] out2_raw_inst,
    output        out2_is_rvc,
    output        ic_pending_out,
    output [31:0] issue_pc_out
);
    // Eight halfwords allow two instructions to straddle a fetch block.
    // A fault or illegal encoding is always replayed at the queue head.
    reg [15:0] q_half [0:7];
    reg [1:0]  q_err  [0:7];
    reg [3:0]  q_count;

    reg [31:0] issue_pc;
    // A fast redirect saves the accepted word unmodified. Apply its
    // increment on the next cycle, off the decode -> prediction path.
    reg [31:2] ic_base;
    reg advance_base;
    wire [31:2] ic_pc = advance_base ? ic_base + 30'd1 : ic_base;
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
    wire        head_ready = head_err0 ? (q_count >= 4'd1) :
                             head_is_16 ? (q_count >= 4'd1) : (q_count >= 4'd2);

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

    wire [15:0] second_lo = head_is_16 ? q_half[1] : q_half[2];
    wire [15:0] second_hi = head_is_16 ? q_half[2] : q_half[3];
    wire [31:0] expanded2;
    wire illegal2;
    exn_rvc_dec dec2(.inst16(second_lo), .inst32(expanded2), .illegal(illegal2));
    assign out2_is_rvc = second_lo[1:0] != 2'b11;
    assign out2_raw_inst = out2_is_rvc ? {16'b0, second_lo} : {second_hi, second_lo};
    assign out2_inst = out2_is_rvc ? expanded2 : out2_raw_inst;
    wire [3:0] first_len = (head_err0 || out_is_rvc) ? 4'd1 : 4'd2;
    wire [3:0] both_len = first_len + (out2_is_rvc ? 4'd1 : 4'd2);
    wire second_fault = head_is_16 ? (|q_err[1] || (!out2_is_rvc && |q_err[2])) :
                                     (|q_err[2] || (!out2_is_rvc && |q_err[3]));
    // Slot 2 lookup still needs its own PC. Target addition in the BPU
    // uses the first PC and instruction length in parallel with this path.
    wire [30:0] pc_after_short = issue_pc[31:1] + 31'd1;
    wire [30:0] pc_after_long  = issue_pc[31:1] + 31'd2;
    assign bpu2_pc_hw = head_is_16 ? pc_after_short : pc_after_long;
    wire second_ready = head_ready && !out_pred_taken && !out_rvc_illegal && !has_err0 &&
                        !has_err1 && q_count >= both_len && !second_fault &&
                        !(out2_is_rvc && illegal2);
    assign out2_valid = second_ready && !ext_redirect;
    // Keep address selection independent of late redirects. Only the request
    // enable is killed; the redirect always wins the state update below.
    wire out_fire = head_ready && out_ready;
    wire two = out_fire && out2_ready && second_ready;
    wire bpu_redirect = (out_fire && out_pred_taken) || (two && bpu2_taken);
    wire any_redirect = ext_redirect || bpu_redirect;
    wire [31:0] redir_pc = ext_redirect ? ext_redirect_pc :
                          two ? bpu2_target : out_pred_target;

    wire [3:0] pop_cnt = !out_fire || any_redirect ? 4'd0 : two ? both_len : first_len;
    wire [3:0] rem_cnt = q_count - pop_cnt;
    wire wide = ic_wide && ic_resp_err == 0;
    wire [3:0] resp_len = (wide ? 4'd4 : 4'd2) - {3'd0, ic_req_skip_q};
    // Each accepted request reserves four halfwords. A redirect either
    // clears the queue or discards the one outstanding response.
    assign ic_resp_ready = 1'b1;
    wire ic_resp_fire = ic_resp_valid && ic_resp_ready;
    wire ic_resp_keep = ic_resp_fire && !ic_drop && !any_redirect;
    wire [3:0] push_cnt = ic_resp_keep ? resp_len : 4'd0;
    wire [3:0] next_q_count = rem_cnt + push_cnt;

    wire ic_slot_free = !ic_pending || (ic_resp_fire && !ic_drop);
    wire bpu_fast_req = bpu_redirect && !ext_redirect;
    wire [31:2] fast_target = out_pred_taken ? out_pred_target[31:2] : bpu2_target[31:2];
    // Compute the sequential candidates in parallel with ready/redirect.
    wire [31:2] plus_one = advance_base ? ic_base + 30'd2 : ic_base + 30'd1;
    wire [31:2] plus_two = advance_base ? ic_base + 30'd3 : ic_base + 30'd2;
    wire [31:2] next_word = (ic_resp_fire && !ic_drop && wide) ? plus_one : ic_pc;
    assign ic_req_valid = ic_slot_free && !ic_drop && !hold_fetch && !ext_redirect &&
                          (bpu_fast_req || next_q_count <= 4'd4);
    assign ic_req_addr = bpu_redirect ? {fast_target[31:2], 2'b00} : {next_word, 2'b00};
    wire ic_accept = ic_req_valid && ic_req_ready;

    wire [63:0] incoming = {ic_next_word, ic_resp_rdata};
    reg [15:0] n_half [0:7];
    reg [1:0] n_err [0:7];
    wire [31:0] int_pop = {28'b0, pop_cnt};
    wire [31:0] int_rem = {28'b0, rem_cnt};
    wire [31:0] int_skip = {31'b0, ic_req_skip_q};
    integer k, j;
    always @(*) begin
        for (k = 0; k < 8; k = k+1) begin
            n_half[k] = 0;
            n_err[k] = 0;
            if (k < rem_cnt) begin
                n_half[k] = q_half[k + int_pop];
                n_err[k] = q_err[k + int_pop];
            end else if (k < next_q_count) begin
                n_half[k] = incoming[16*(k - int_rem + int_skip) +: 16];
                n_err[k] = ic_resp_err;
            end
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            q_count         <= 4'd0;
            issue_pc        <= RESET_PC;
            ic_base         <= RESET_PC[31:2];
            advance_base    <= 0;
            first_half_skip <= RESET_PC[1];
            ic_pending      <= 1'b0;
            ic_drop         <= 1'b0;
            ic_req_skip_q   <= 1'b0;
            for (j = 0; j < 8; j = j + 1) begin
                q_half[j] <= 16'b0;
                q_err[j]  <= 2'b00;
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
                q_count  <= 4'd0;
                issue_pc <= redir_pc;
                if (bpu_fast_req && ic_accept) begin
                    ic_req_skip_q   <= redir_pc[1];
                    first_half_skip <= 1'b0;
                    ic_base         <= fast_target;
                    advance_base    <= 1;
                end else begin
                    ic_base         <= redir_pc[31:2];
                    advance_base    <= 0;
                    first_half_skip <= redir_pc[1];
                    if (ic_pending && !ic_resp_fire)
                        ic_drop <= 1'b1;
                end
            end else begin
                if (ic_accept) begin
                    ic_req_skip_q   <= first_half_skip;
                    first_half_skip <= 1'b0;
                    ic_base         <= (ic_resp_fire && !ic_drop && wide) ? plus_two : plus_one;
                end else begin
                    ic_base         <= next_word;
                end
                advance_base <= 0;
                q_count <= next_q_count;
                for (j = 0; j < 8; j = j + 1) begin
                    q_half[j] <= n_half[j];
                    q_err[j]  <= n_err[j];
                end
                if (out_fire) begin
                    issue_pc <= issue_pc + {27'd0, pop_cnt, 1'b0};
                end
            end
        end
    end
endmodule
