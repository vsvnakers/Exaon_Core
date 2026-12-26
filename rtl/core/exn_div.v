module exn_div (
    input         clk,
    input         rst,
    input         flush,
    input         start,
    input  [31:0] operand_a,
    input  [31:0] operand_b,
    input  [1:0]  div_op,    // 00: DIV, 01: DIVU, 10: REM, 11: REMU
    output reg    done,
    output [31:0] result
);
    // 32-cycle radix-2 restoring divider with RV32M divide-by-zero and
    // INT_MIN / -1 semantics.
    reg        busy;
    reg        is_rem;
    reg        neg_quot;
    reg        neg_rem;
    reg [4:0]  count;
    reg [31:0] divisor;
    reg [31:0] rem;
    reg [31:0] quot;

    wire signed_div = !div_op[0];
    wire [31:0] abs_dividend = (signed_div && operand_a[31]) ? -operand_a : operand_a;
    wire [31:0] abs_divisor  = (signed_div && operand_b[31]) ? -operand_b : operand_b;

    wire [32:0] trial     = {rem, quot[31]};
    wire        sub_ok    = (trial >= {1'b0, divisor});
    wire [31:0] next_rem  = sub_ok ? (trial[31:0] - divisor) : trial[31:0];
    wire [31:0] next_quot = {quot[30:0], sub_ok};

    wire [31:0] raw_res = is_rem ? rem : quot;
    wire        neg_res = is_rem ? neg_rem : neg_quot;
    assign result       = neg_res ? -raw_res : raw_res;

    always @(posedge clk) begin
        if (rst) begin
            busy     <= 1'b0;
            done     <= 1'b0;
            is_rem   <= 1'b0;
            neg_quot <= 1'b0;
            neg_rem  <= 1'b0;
            count    <= 5'd0;
            divisor  <= 32'b0;
            rem      <= 32'b0;
            quot     <= 32'b0;
        end else if (flush) begin
            busy <= 1'b0;
            done <= 1'b0;
        end else begin
            done <= 1'b0;
            if (start && !busy) begin
                busy     <= 1'b1;
                count    <= 5'd0;
                is_rem   <= div_op[1];
                neg_quot <= signed_div && (operand_a[31] ^ operand_b[31]) && (operand_b != 32'd0);
                neg_rem  <= signed_div && operand_a[31];
                divisor  <= abs_divisor;
                rem      <= 32'b0;
                quot     <= abs_dividend;
            end else if (busy) begin
                rem   <= next_rem;
                quot  <= next_quot;
                count <= count + 5'd1;
                if (count == 5'd31) begin
                    busy <= 1'b0;
                    done <= 1'b1;
                end
            end
        end
    end
endmodule
