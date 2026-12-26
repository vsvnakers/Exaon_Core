module exn_alu #(
    parameter COMBINATIONAL_MUL = 0
)(
    input       [31:0] src_a,
    input       [31:0] src_b,
    input       [3:0]  alu_ctrl,
    input       [2:0]  funct3,
    input              is_m_ext,
    output reg  [31:0] alu_out
);
    wire signed [31:0] signed_a = src_a;
    wire signed [31:0] signed_b = src_b;

    wire sub_mode = (alu_ctrl == 4'b0001) || (alu_ctrl == 4'b0011) || (alu_ctrl == 4'b0100);
    wire [32:0] arithmetic = {1'b0, src_a} +
                             {1'b0, src_b ^ {32{sub_mode}}} + {32'b0, sub_mode};
    wire signed_less = (src_a[31] != src_b[31]) ? src_a[31] : arithmetic[31];

    // Share one arithmetic right shifter for SLL/SRL/SRA via bit reversal.
    wire shift_left = (alu_ctrl == 4'b0010);
    wire [31:0] reversed_a, shift_input, shifted, reversed_shifted;
    genvar bit_index;
    generate for (bit_index = 0; bit_index < 32; bit_index = bit_index + 1) begin : reverse_bits
        assign reversed_a[bit_index] = src_a[31 - bit_index];
        assign reversed_shifted[bit_index] = shifted[31 - bit_index];
    end endgenerate

    assign shift_input = shift_left ? reversed_a : src_a;
    wire signed [32:0] shift_extended = {(alu_ctrl == 4'b0111) && src_a[31], shift_input};
    /* verilator lint_off UNUSEDSIGNAL */
    wire signed [32:0] shifted_full = shift_extended >>> src_b[4:0];
    wire signed [65:0] mul_product;
    /* verilator lint_on UNUSEDSIGNAL */
    assign shifted = shifted_full[31:0];

    generate if (COMBINATIONAL_MUL) begin : comb_mul
        wire signed [32:0] mul_a = {(funct3 == 3'b001 || funct3 == 3'b010) && src_a[31], src_a};
        wire signed [32:0] mul_b = {(funct3 == 3'b001) && src_b[31], src_b};
        assign mul_product = mul_a * mul_b;
    end else begin : no_comb_mul
        assign mul_product = 66'sb0;
    end endgenerate

    always @(*) begin
        if (is_m_ext) begin
            case (funct3)
                3'b000:  alu_out = mul_product[31:0];
                3'b001:  alu_out = mul_product[63:32];
                3'b010:  alu_out = mul_product[63:32];
                3'b011:  alu_out = mul_product[63:32];
                default: alu_out = 32'b0;
            endcase
        end else begin
            case (alu_ctrl)
                4'b0000, 4'b0001: alu_out = arithmetic[31:0];
                4'b0010:          alu_out = reversed_shifted;
                4'b0011:          alu_out = {31'b0, signed_less};
                4'b0100:          alu_out = {31'b0, !arithmetic[32]};
                4'b0101:          alu_out = signed_a ^ signed_b;
                4'b0110, 4'b0111: alu_out = shifted;
                4'b1000:          alu_out = signed_a | signed_b;
                4'b1001:          alu_out = signed_a & signed_b;
                4'b1010:          alu_out = signed_b;
                default:          alu_out = 32'b0;
            endcase
        end
    end
endmodule
