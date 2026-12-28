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
    // 16-cycle radix-4 restoring divider with RV32M divide-by-zero and
    // INT_MIN / -1 semantics.
    reg        busy;
    reg        is_rem;
    reg        neg_quot;
    reg        neg_rem;
    reg [3:0]  count;
    reg [31:0] divisor;
    reg [33:0] triple;
    reg [31:0] rem;
    reg [31:0] quot;

    wire signed_div = !div_op[0];
    wire [31:0] abs_dividend = (signed_div && operand_a[31]) ? -operand_a : operand_a;
    wire [31:0] abs_divisor  = (signed_div && operand_b[31]) ? -operand_b : operand_b;

    // Compare against D, 2D and 3D in parallel. A valid digit leaves a nonnegative 32-bit remainder.
    // Subtracting zero always selects digit 3, yielding the mandated
    // all-ones quotient and preserving the dividend as the remainder.
    wire [33:0] trial = {rem, quot[31:30]};
    wire [34:0] diff1 = {1'b0,trial} - {3'b0,divisor};
    wire [34:0] diff2 = {1'b0,trial} - {2'b0,divisor,1'b0};
    wire [34:0] diff3 = {1'b0,trial} - {1'b0,triple};
    wire [1:0] digit = (~|diff3[34:32]) ? 2'd3 : (~|diff2[34:32]) ? 2'd2 : (~|diff1[34:32]) ? 2'd1 : 2'd0;
    wire [31:0] next_rem = (~|diff3[34:32]) ? diff3[31:0] :
                           (~|diff2[34:32]) ? diff2[31:0] :
                           (~|diff1[34:32]) ? diff1[31:0] : trial[31:0];
    wire [31:0] next_quot = {quot[29:0], digit};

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
            count    <= 4'd0;
            divisor  <= 32'b0;
            triple   <= 34'b0;
            rem      <= 32'b0;
            quot     <= 32'b0;
        end else if (flush) begin
            busy <= 1'b0;
            done <= 1'b0;
        end else begin
            done <= 1'b0;
            if (start && !busy) begin
                busy     <= 1'b1;
                count    <= 4'd0;
                is_rem   <= div_op[1];
                neg_quot <= signed_div && (operand_a[31] ^ operand_b[31]) && (operand_b != 32'd0);
                neg_rem  <= signed_div && operand_a[31];
                divisor  <= abs_divisor;
                triple   <= {2'b0,abs_divisor} + {1'b0,abs_divisor,1'b0};
                rem      <= 32'b0;
                quot     <= abs_dividend;
            end else if (busy) begin
                rem   <= next_rem;
                quot  <= next_quot;
                count <= count + 4'd1;
                if (count == 4'd15) begin
                    busy <= 1'b0;
                    done <= 1'b1;
                end
            end
        end
    end
endmodule
