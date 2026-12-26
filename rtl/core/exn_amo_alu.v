module exn_amo_alu (
    input      [4:0]  amo_op,
    input      [31:0] old_val,
    input      [31:0] src2_val,
    output reg [31:0] new_val
);
    wire signed [31:0] old_s  = old_val;
    wire signed [31:0] src2_s = src2_val;

    always @(*) begin
        case (amo_op)
            5'b00001: new_val = src2_val;                                   // AMOSWAP.W
            5'b00000: new_val = old_val + src2_val;                         // AMOADD.W
            5'b00100: new_val = old_val ^ src2_val;                         // AMOXOR.W
            5'b01100: new_val = old_val & src2_val;                         // AMOAND.W
            5'b01000: new_val = old_val | src2_val;                         // AMOOR.W
            5'b10000: new_val = (old_s < src2_s) ? old_val : src2_val;      // AMOMIN.W
            5'b10100: new_val = (old_s > src2_s) ? old_val : src2_val;      // AMOMAX.W
            5'b11000: new_val = (old_val < src2_val) ? old_val : src2_val;  // AMOMINU.W
            5'b11100: new_val = (old_val > src2_val) ? old_val : src2_val;  // AMOMAXU.W
            default:  new_val = src2_val;
        endcase
    end
endmodule
