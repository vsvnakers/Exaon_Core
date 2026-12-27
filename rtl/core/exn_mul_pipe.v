module exn_mul_pipe #(
    parameter REGISTER_OUTPUT = 1
)(
    input             clk,
    input             rst,
    input             flush,
    input             start,
    input      [31:0] operand_a,
    input      [31:0] operand_b,
    input      [1:0]  mul_op,    // 00: MUL, 01: MULH, 10: MULHSU, 11: MULHU
    output            done,
    output     [31:0] result
);
    // 3-stage pipelined 32x32 multiplier via unsigned 16x16 decomposition
    // plus modular sign-correction for MULH and MULHSU.
    wire sign_a = (mul_op == 2'b01) || (mul_op == 2'b10);
    wire sign_b = (mul_op == 2'b01);

    wire [15:0] a_lo = operand_a[15:0];
    wire [15:0] a_hi = operand_a[31:16];
    wire [15:0] b_lo = operand_b[15:0];
    wire [15:0] b_hi = operand_b[31:16];

    wire [31:0] corr_a = (sign_a && operand_a[31]) ? operand_b : 32'd0;
    wire [31:0] corr_b = (sign_b && operand_b[31]) ? operand_a : 32'd0;

    // Stage 1 registers: four 16x16 partial products + sign correction
    reg        s1_valid;
    reg        s1_high;
    reg [31:0] s1_ll, s1_lh, s1_hl, s1_hh;
    reg [31:0] s1_corr_hi;

    // Stage 2 combinational reduction
    wire [32:0] s1_mid     = {1'b0, s1_lh} + {1'b0, s1_hl};
    wire [16:0] s1_lo_hi   = {1'b0, s1_ll[31:16]} + {1'b0, s1_mid[15:0]};
    wire [31:0] s1_lo_full = {s1_lo_hi[15:0], s1_ll[15:0]};
    wire [31:0] s1_hi_pre  = s1_hh + {15'd0, s1_mid[32:16]};

    // Stage 2 registers
    reg        s2_valid;
    reg        s2_high;
    reg        s2_carry;
    reg [31:0] s2_lo;
    reg [31:0] s2_hi_pre;
    reg [31:0] s2_corr_hi;

    // Stage 3 combinational final high-word adjustment
    wire [31:0] s2_hi_final = s2_hi_pre + {31'd0, s2_carry} - s2_corr_hi;

    always @(posedge clk) begin
        if (rst) begin
            s1_valid   <= 1'b0;
            s1_high    <= 1'b0;
            s1_ll      <= 32'b0;
            s1_lh      <= 32'b0;
            s1_hl      <= 32'b0;
            s1_hh      <= 32'b0;
            s1_corr_hi <= 32'b0;

            s2_valid   <= 1'b0;
            s2_high    <= 1'b0;
            s2_carry   <= 1'b0;
            s2_lo      <= 32'b0;
            s2_hi_pre  <= 32'b0;
            s2_corr_hi <= 32'b0;
        end else if (flush) begin
            s1_valid <= 1'b0;
            s2_valid <= 1'b0;
        end else begin
            // Stage 1
            s1_valid <= start;
            if (start) begin
                s1_high    <= (mul_op != 2'b00);
                s1_ll      <= a_lo * b_lo;
                s1_lh      <= a_lo * b_hi;
                s1_hl      <= a_hi * b_lo;
                s1_hh      <= a_hi * b_hi;
                s1_corr_hi <= corr_a + corr_b;
            end

            // Stage 2
            s2_valid <= s1_valid;
            if (s1_valid) begin
                s2_high    <= s1_high;
                s2_carry   <= s1_lo_hi[16];
                s2_lo      <= s1_lo_full;
                s2_hi_pre  <= s1_hi_pre;
                s2_corr_hi <= s1_corr_hi;
            end
        end
    end

    // The core uses the architectural write port for the third register.
    // Standalone users retain the registered three-cycle interface.
    wire [31:0] product = s2_high ? s2_hi_final : s2_lo;
    generate
        if (REGISTER_OUTPUT != 0) begin : gen_registered
            reg valid_q;
            reg [31:0] product_q;
            always @(posedge clk) begin
                if (rst || flush) valid_q <= 1'b0;
                else valid_q <= s2_valid;
                if (rst) product_q <= 32'b0;
                else if (!flush && s2_valid) product_q <= product;
            end
            assign done = valid_q;
            assign result = product_q;
        end else begin : gen_writeback
            assign done = s2_valid;
            assign result = product;
        end
    endgenerate
endmodule
