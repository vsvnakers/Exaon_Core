module exn_branch (
    input  [31:0] rs1_val,
    input  [31:0] rs2_val,
    input  [2:0]  funct3,
    output reg    taken
);
    // Share one 33-bit subtraction for signed and unsigned comparisons.
    /* verilator lint_off UNUSEDSIGNAL */
    wire [32:0] diff = {1'b0, rs1_val} - {1'b0, rs2_val};
    /* verilator lint_on UNUSEDSIGNAL */
    wire eq   = (rs1_val == rs2_val);
    wire lt_u = diff[32];
    wire lt_s = (rs1_val[31] != rs2_val[31]) ? rs1_val[31] : diff[31];

    always @(*) begin
        case (funct3)
            3'b000:  taken = eq;
            3'b001:  taken = !eq;
            3'b100:  taken = lt_s;
            3'b101:  taken = !lt_s;
            3'b110:  taken = lt_u;
            3'b111:  taken = !lt_u;
            default: taken = 1'b0;
        endcase
    end
endmodule
