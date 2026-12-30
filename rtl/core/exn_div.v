module exn_div #(parameter XLEN = 32) (
    input         clk,
    input         rst,
    input         flush,
    input         start,
    input  [XLEN-1:0] operand_a,
    input  [XLEN-1:0] operand_b,
    input  [1:0]  div_op,    // 00: DIV, 01: DIVU, 10: REM, 11: REMU
    output reg    done,
    output [XLEN-1:0] result
);
    // XLEN/2-cycle radix-4 restoring divider with divide-by-zero and
    // INT_MIN / -1 semantics.
    reg        busy;
    reg        is_rem;
    reg        neg_quot;
    reg        neg_rem;
    reg [$clog2(XLEN/2)-1:0] count;
    reg [XLEN-1:0] divisor;
    reg [XLEN+1:0] triple;
    reg [XLEN-1:0] rem;
    reg [XLEN-1:0] quot;

    wire signed_div = !div_op[0];
    wire [XLEN-1:0] abs_dividend = (signed_div && operand_a[XLEN-1]) ? -operand_a : operand_a;
    wire [XLEN-1:0] abs_divisor  = (signed_div && operand_b[XLEN-1]) ? -operand_b : operand_b;

    // Compare against D, 2D and 3D in parallel. A valid digit leaves a nonnegative XLEN-bit remainder.
    // Subtracting zero always selects digit 3, yielding the mandated
    // all-ones quotient and preserving the dividend as the remainder.
    wire [XLEN+1:0] trial = {rem, quot[XLEN-1:XLEN-2]};
    wire [XLEN+2:0] diff1 = {1'b0,trial} - {3'b0,divisor};
    wire [XLEN+2:0] diff2 = {1'b0,trial} - {2'b0,divisor,1'b0};
    wire [XLEN+2:0] diff3 = {1'b0,trial} - {1'b0,triple};
    wire [1:0] digit = (~|diff3[XLEN+2:XLEN]) ? 2'd3 : (~|diff2[XLEN+2:XLEN]) ? 2'd2 : (~|diff1[XLEN+2:XLEN]) ? 2'd1 : 2'd0;
    wire [XLEN-1:0] next_rem = (~|diff3[XLEN+2:XLEN]) ? diff3[XLEN-1:0] :
                           (~|diff2[XLEN+2:XLEN]) ? diff2[XLEN-1:0] :
                           (~|diff1[XLEN+2:XLEN]) ? diff1[XLEN-1:0] : trial[XLEN-1:0];
    wire [XLEN-1:0] next_quot = {quot[XLEN-3:0], digit};

    wire [XLEN-1:0] raw_res = is_rem ? rem : quot;
    wire        neg_res = is_rem ? neg_rem : neg_quot;
    assign result       = neg_res ? -raw_res : raw_res;

    always @(posedge clk) begin
        if (rst) begin
            busy     <= 1'b0;
            done     <= 1'b0;
            is_rem   <= 1'b0;
            neg_quot <= 1'b0;
            neg_rem  <= 1'b0;
            count    <= 0;
            divisor  <= {XLEN{1'b0}};
            triple   <= {(XLEN+2){1'b0}};
            rem      <= {XLEN{1'b0}};
            quot     <= {XLEN{1'b0}};
        end else if (flush) begin
            busy <= 1'b0;
            done <= 1'b0;
        end else begin
            done <= 1'b0;
            if (start && !busy) begin
                busy     <= 1'b1;
                count    <= 0;
                is_rem   <= div_op[1];
                neg_quot <= signed_div && (operand_a[XLEN-1] ^ operand_b[XLEN-1]) && (operand_b != {XLEN{1'b0}});
                neg_rem  <= signed_div && operand_a[XLEN-1];
                divisor  <= abs_divisor;
                triple   <= {2'b0,abs_divisor} + {1'b0,abs_divisor,1'b0};
                rem      <= {XLEN{1'b0}};
                quot     <= abs_dividend;
            end else if (busy) begin
                rem   <= next_rem;
                quot  <= next_quot;
                count <= count + 1'b1;
                if (&count) begin
                    busy <= 1'b0;
                    done <= 1'b1;
                end
            end
        end
    end
endmodule
