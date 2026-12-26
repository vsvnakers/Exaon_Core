module exn_imm_gen (
    input      [31:0] inst,
    output reg [31:0] imm_out
);
    wire [6:0] opcode = inst[6:0];

    always @(*) begin
        case (opcode)
            7'b0110111, 7'b0010111: begin // U-type
                imm_out = {inst[31:12], 12'b0};
            end
            7'b1100011: begin // B-type
                imm_out = {{19{inst[31]}}, inst[31], inst[7], inst[30:25], inst[11:8], 1'b0};
            end
            7'b0100011: begin // S-type
                imm_out = {{20{inst[31]}}, inst[31:25], inst[11:7]};
            end
            7'b1101111: begin // J-type
                imm_out = {{11{inst[31]}}, inst[31], inst[19:12], inst[20], inst[30:21], 1'b0};
            end
            7'b1100111, 7'b0010011, 7'b0000011: begin // I-type
                imm_out = {{20{inst[31]}}, inst[31:20]};
            end
            default: imm_out = 32'b0;
        endcase
    end
endmodule
