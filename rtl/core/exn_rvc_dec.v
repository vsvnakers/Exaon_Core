module exn_rvc_dec #(parameter XLEN = 32) (
    input      [15:0] inst16,
    output reg [31:0] inst32,
    output reg        illegal
);
    wire [1:0] op     = inst16[1:0];
    wire [2:0] funct3 = inst16[15:13];
    wire [4:0] rd     = inst16[11:7];
    wire [4:0] rs2    = inst16[6:2];
    wire [4:0] rd_p   = {2'b01, inst16[4:2]};
    wire [4:0] rs1_p  = {2'b01, inst16[9:7]};
    wire [4:0] rs2_p  = {2'b01, inst16[4:2]};

    // Common immediates
    wire [11:0] imm_ci     = {{6{inst16[12]}}, inst16[12], inst16[6:2]};
    wire [11:0] imm_addi4  = {2'b00, inst16[10:7], inst16[12:11], inst16[5], inst16[6], 2'b00};
    wire [11:0] imm_addi16 = {{3{inst16[12]}}, inst16[4:3], inst16[5], inst16[2], inst16[6], 4'b0000};
    wire [11:0] imm_lw_sw  = {5'b00000, inst16[5], inst16[12:10], inst16[6], 2'b00};
    wire [11:0] imm_lwsp   = {4'b0000, inst16[3:2], inst16[12], inst16[6:4], 2'b00};
    wire [11:0] imm_swsp   = {4'b0000, inst16[8:7], inst16[12:9], 2'b00};

    wire [11:0] imm_ld = {4'b0, inst16[6:5], inst16[12:10], 3'b0};
    wire [11:0] imm_ldsp = {3'b0, inst16[4:2], inst16[12], inst16[6:5], 3'b0};
    wire [11:0] imm_sdsp = {3'b0, inst16[9:7], inst16[12:10], 3'b0};

    // CJ jump immediate: inst[12:2] -> offset[11|4|9:8|10|6|7|3:1|5]
    wire [9:0] cj_imm10_1  = {inst16[8], inst16[10:9], inst16[6], inst16[7],
                              inst16[2], inst16[11], inst16[5:3]};
    wire [31:0] cj_jal_x1  = {inst16[12], cj_imm10_1, inst16[12], {8{inst16[12]}}, 5'd1, 7'h6f};
    wire [31:0] cj_jal_x0  = {inst16[12], cj_imm10_1, inst16[12], {8{inst16[12]}}, 5'd0, 7'h6f};

    // CB branch immediate: offset[8|4:3] = inst[12:10], offset[7:6|2:1|5] = inst[6:2]
    wire [5:0] cb_imm10_5  = {{3{inst16[12]}}, inst16[6:5], inst16[2]};
    wire [3:0] cb_imm4_1   = {inst16[11:10], inst16[4:3]};

    always @(*) begin
        inst32  = 32'h0000_0000;
        illegal = 1'b0;

        case (op)
            // ---------------------------------------------------------
            // Quadrant 0 (op = 00)
            // ---------------------------------------------------------
            2'b00: begin
                case (funct3)
                    3'b000: begin // C.ADDI4SPN
                        if (inst16[12:5] == 8'd0)
                            illegal = 1'b1;
                        else
                            inst32 = {imm_addi4, 5'd2, 3'b000, rd_p, 7'h13};
                    end
                    3'b010: begin // C.LW
                        inst32 = {imm_lw_sw, rs1_p, 3'b010, rd_p, 7'h03};
                    end
                    3'b110: begin // C.SW
                        inst32 = {imm_lw_sw[11:5], rs2_p, rs1_p, 3'b010, imm_lw_sw[4:0], 7'h23};
                    end
                    3'b011: begin // C.LD / C.LDSP
                        illegal = XLEN != 64 || rd_p == 0;
                        inst32 = {imm_ld, rs1_p, 3'b011, rd_p, 7'h03};
                    end
                    3'b111: begin // C.SD / C.SDSP
                        illegal = XLEN != 64;
                        inst32 = {imm_ld[11:5], rs2_p, rs1_p, 3'b011, imm_ld[4:0], 7'h23};
                    end
                    default: illegal = 1'b1;
                endcase
            end

            // ---------------------------------------------------------
            // Quadrant 1 (op = 01)
            // ---------------------------------------------------------
            2'b01: begin
                case (funct3)
                    3'b000: begin // C.NOP / C.ADDI
                        inst32 = {imm_ci, rd, 3'b000, rd, 7'h13};
                    end
                    3'b001: begin // C.JAL (RV32)
                        if (XLEN == 64) begin // C.ADDIW
                            illegal = rd == 0;
                            inst32 = {imm_ci, rd, 3'b000, rd, 7'h1b};
                        end else inst32 = cj_jal_x1;
                    end
                    3'b010: begin // C.LI
                        inst32 = {imm_ci, 5'd0, 3'b000, rd, 7'h13};
                    end
                    3'b011: begin // C.ADDI16SP / C.LUI
                        if ({inst16[12], inst16[6:2]} == 6'd0) begin
                            illegal = 1'b1;
                        end else if (rd == 5'd2) begin
                            inst32 = {imm_addi16, 5'd2, 3'b000, 5'd2, 7'h13};
                        end else begin
                            inst32 = {{15{inst16[12]}}, inst16[6:2], rd, 7'h37};
                        end
                    end
                    3'b100: begin
                        case (inst16[11:10])
                            2'b00: begin // C.SRLI
                                if (XLEN == 32 && inst16[12])
                                    illegal = 1'b1;
                                else
                                    inst32 = {6'h00, inst16[12], inst16[6:2], rs1_p, 3'b101, rs1_p, 7'h13};
                            end
                            2'b01: begin // C.SRAI
                                if (XLEN == 32 && inst16[12])
                                    illegal = 1'b1;
                                else
                                    inst32 = {6'h10, inst16[12], inst16[6:2], rs1_p, 3'b101, rs1_p, 7'h13};
                            end
                            2'b10: begin // C.ANDI
                                inst32 = {imm_ci, rs1_p, 3'b111, rs1_p, 7'h13};
                            end
                            2'b11: begin
                                if (inst16[12]) begin // C.SUBW / C.ADDW
                                    illegal = XLEN != 64 || inst16[6];
                                    inst32 = {1'b0, ~inst16[5], 5'b0, rs2_p, rs1_p, 3'b000, rs1_p, 7'h3b};
                                end else begin
                                    case (inst16[6:5])
                                        2'b00: inst32 = {7'h20, rs2_p, rs1_p, 3'b000, rs1_p, 7'h33}; // C.SUB
                                        2'b01: inst32 = {7'h00, rs2_p, rs1_p, 3'b100, rs1_p, 7'h33}; // C.XOR
                                        2'b10: inst32 = {7'h00, rs2_p, rs1_p, 3'b110, rs1_p, 7'h33}; // C.OR
                                        2'b11: inst32 = {7'h00, rs2_p, rs1_p, 3'b111, rs1_p, 7'h33}; // C.AND
                                    endcase
                                end
                            end
                        endcase
                    end
                    3'b101: begin // C.J
                        inst32 = cj_jal_x0;
                    end
                    3'b110: begin // C.BEQZ
                        inst32 = {inst16[12], cb_imm10_5, 5'd0, rs1_p, 3'b000, cb_imm4_1, inst16[12], 7'h63};
                    end
                    3'b111: begin // C.BNEZ
                        inst32 = {inst16[12], cb_imm10_5, 5'd0, rs1_p, 3'b001, cb_imm4_1, inst16[12], 7'h63};
                    end
                endcase
            end

            // ---------------------------------------------------------
            // Quadrant 2 (op = 10)
            // ---------------------------------------------------------
            2'b10: begin
                case (funct3)
                    3'b000: begin // C.SLLI
                        if (XLEN == 32 && inst16[12])
                            illegal = 1'b1;
                        else
                            inst32 = {6'h00, inst16[12], inst16[6:2], rd, 3'b001, rd, 7'h13};
                    end
                    3'b010: begin // C.LWSP
                        if (rd == 5'd0)
                            illegal = 1'b1;
                        else
                            inst32 = {imm_lwsp, 5'd2, 3'b010, rd, 7'h03};
                    end
                    3'b100: begin
                        if (!inst16[12]) begin
                            if (rs2 == 5'd0) begin
                                if (rd == 5'd0)
                                    illegal = 1'b1;
                                else // C.JR
                                    inst32 = {12'd0, rd, 3'b000, 5'd0, 7'h67};
                            end else begin // C.MV
                                inst32 = {7'h00, rs2, 5'd0, 3'b000, rd, 7'h33};
                            end
                        end else begin
                            if (rs2 == 5'd0) begin
                                if (rd == 5'd0) // C.EBREAK
                                    inst32 = 32'h0010_0073;
                                else // C.JALR
                                    inst32 = {12'd0, rd, 3'b000, 5'd1, 7'h67};
                            end else begin // C.ADD
                                inst32 = {7'h00, rs2, rd, 3'b000, rd, 7'h33};
                            end
                        end
                    end
                    3'b110: begin // C.SWSP
                        inst32 = {imm_swsp[11:5], rs2, 5'd2, 3'b010, imm_swsp[4:0], 7'h23};
                    end
                    3'b011: begin // C.LD / C.LDSP
                        illegal = XLEN != 64 || rd == 0;
                        inst32 = {imm_ldsp, 5'd2, 3'b011, rd, 7'h03};
                    end
                    3'b111: begin // C.SD / C.SDSP
                        illegal = XLEN != 64;
                        inst32 = {imm_sdsp[11:5], rs2, 5'd2, 3'b011, imm_sdsp[4:0], 7'h23};
                    end
                    default: illegal = 1'b1;
                endcase
            end

            default: illegal = 1'b1;
        endcase
    end
endmodule
