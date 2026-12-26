module exn_muldiv (
    input         clk,
    input         rst,
    input         flush,
    input         start,
    input  [31:0] operand_a,
    input  [31:0] operand_b,
    input  [2:0]  funct3,
    output        done,
    output [31:0] result
);
    // RV32M execution wrapper:
    // - funct3[2] == 0: 3-stage pipelined multiplier (exn_mul_pipe, 3 cycles)
    // - funct3[2] == 1: iterative restoring divider  (exn_div, 32 cycles)
    reg busy;
    reg active_div;

    wire mul_start = start && !busy && !funct3[2];
    wire div_start = start && !busy &&  funct3[2];

    wire        mul_done, div_done;
    wire [31:0] mul_result, div_result;

    assign done   = active_div ? div_done   : mul_done;
    assign result = active_div ? div_result : mul_result;

    always @(posedge clk) begin
        if (rst) begin
            busy       <= 1'b0;
            active_div <= 1'b0;
        end else if (flush) begin
            busy <= 1'b0;
        end else begin
            if (start && !busy) begin
                busy       <= 1'b1;
                active_div <= funct3[2];
            end else if (busy && done) begin
                busy <= 1'b0;
            end
        end
    end

    exn_mul_pipe u_mul_pipe (
        .clk       (clk),
        .rst       (rst),
        .flush     (flush),
        .start     (mul_start),
        .operand_a (operand_a),
        .operand_b (operand_b),
        .mul_op    (funct3[1:0]),
        .done      (mul_done),
        .result    (mul_result)
    );

    exn_div u_div (
        .clk       (clk),
        .rst       (rst),
        .flush     (flush),
        .start     (div_start),
        .operand_a (operand_a),
        .operand_b (operand_b),
        .div_op    (funct3[1:0]),
        .done      (div_done),
        .result    (div_result)
    );
endmodule
