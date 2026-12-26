module exn_decoder (
    /* verilator lint_off UNUSEDSIGNAL */
    input  [31:0]    inst,
    /* verilator lint_on UNUSEDSIGNAL */
    output reg       do_jump,
    output reg       reg_write,
    output reg       mem_read,
    output reg       mem_write,
    output reg [2:0] mem_size,
    output reg [2:0] branch_op,
    output reg [3:0] alu_ctrl,
    output reg       alu_src_a,
    output reg       alu_src_b,
    output reg [1:0] wb_sel,     // 00=alu, 01=mem, 10=pc+4, 11=csr
    output reg       is_csr,
    output reg [1:0] csr_op,     // 00=none, 01=rw, 10=rs, 11=rc
    output reg       is_m_ext,
    output reg       is_amo,
    output reg       is_mret,
    output reg       is_sret,
    output reg       is_sfence_vma,
    output reg       is_wfi,
    output reg       is_ecall
);
    wire [6:0] opcode = inst[6:0];
    wire [6:0] funct7 = inst[31:25];
    wire [2:0] funct3 = inst[14:12];

    always @(*) begin
        if (opcode == 7'b0110011) begin
            if (funct7 == 7'b0000001) begin
                case (funct3)
                    3'b000:  alu_ctrl = 4'b1011;
                    3'b001:  alu_ctrl = 4'b1100;
                    3'b010:  alu_ctrl = 4'b1101;
                    3'b011:  alu_ctrl = 4'b1110;
                    3'b100, 3'b101, 3'b110, 3'b111: alu_ctrl = 4'b1011;
                    default: alu_ctrl = 4'b1111;
                endcase
            end else begin
                case ({funct7, funct3})
                    10'b0000000_000: alu_ctrl = 4'b0000;
                    10'b0100000_000: alu_ctrl = 4'b0001;
                    10'b0000000_001: alu_ctrl = 4'b0010;
                    10'b0000000_010: alu_ctrl = 4'b0011;
                    10'b0000000_011: alu_ctrl = 4'b0100;
                    10'b0000000_100: alu_ctrl = 4'b0101;
                    10'b0000000_101: alu_ctrl = 4'b0110;
                    10'b0100000_101: alu_ctrl = 4'b0111;
                    10'b0000000_110: alu_ctrl = 4'b1000;
                    10'b0000000_111: alu_ctrl = 4'b1001;
                    default:         alu_ctrl = 4'b1111;
                endcase
            end
        end else if (opcode == 7'b0010011) begin
            case (funct3)
                3'b000: alu_ctrl = 4'b0000;
                3'b001: alu_ctrl = 4'b0010;
                3'b010: alu_ctrl = 4'b0011;
                3'b011: alu_ctrl = 4'b0100;
                3'b100: alu_ctrl = 4'b0101;
                3'b101: begin
                    if (funct7 == 7'b0000000)      alu_ctrl = 4'b0110;
                    else if (funct7 == 7'b0100000) alu_ctrl = 4'b0111;
                    else                           alu_ctrl = 4'b1111;
                end
                3'b110:  alu_ctrl = 4'b1000;
                3'b111:  alu_ctrl = 4'b1001;
                default: alu_ctrl = 4'b1111;
            endcase
        end else if (opcode == 7'b1101111 || (opcode == 7'b1100111 && funct3 == 3'b000) ||
                     opcode == 7'b0010111 || opcode == 7'b1100011 ||
                     opcode == 7'b0000011 || opcode == 7'b0100011 ||
                     opcode == 7'b0101111) begin
            alu_ctrl = 4'b0000;
        end else if (opcode == 7'b0110111) begin
            alu_ctrl = 4'b1010;
        end else begin
            alu_ctrl = 4'b1111;
        end
    end

    always @(*) begin
        do_jump   = 1'b0;
        reg_write = 1'b0;
        mem_read  = 1'b0;
        mem_write = 1'b0;
        mem_size  = 3'b111;
        branch_op = 3'b010;
        alu_src_a = 1'b1; // 0=pc, 1=rs1
        alu_src_b = 1'b0; // 0=rs2, 1=imm
        wb_sel    = 2'b00;
        is_csr    = 1'b0;
        csr_op    = 2'b00;
        is_m_ext      = 1'b0;
        is_amo        = 1'b0;
        is_mret       = 1'b0;
        is_sret       = 1'b0;
        is_sfence_vma = 1'b0;
        is_wfi        = 1'b0;
        is_ecall      = 1'b0;

        case (opcode)
            7'b0110111, 7'b0010111: begin // LUI, AUIPC
                reg_write = 1'b1;
                alu_src_a = 1'b0;
                alu_src_b = 1'b1;
                wb_sel    = 2'b00;
            end
            7'b0110011: begin // R-type (RV32I + RV32M)
                reg_write = 1'b1;
                alu_src_a = 1'b1;
                alu_src_b = 1'b0;
                wb_sel    = 2'b00;
                is_m_ext  = (funct7 == 7'b0000001);
            end
            7'b0010011: begin // I-type ALU
                reg_write = 1'b1;
                alu_src_a = 1'b1;
                alu_src_b = 1'b1;
                wb_sel    = 2'b00;
            end
            7'b0000011: begin // Load
                reg_write = 1'b1;
                mem_read  = 1'b1;
                alu_src_a = 1'b1;
                alu_src_b = 1'b1;
                wb_sel    = 2'b01;
                case (funct3)
                    3'b000, 3'b001, 3'b010, 3'b100, 3'b101: mem_size = funct3;
                    default: mem_size = 3'b111;
                endcase
            end
            7'b0100011: begin // Store
                mem_write = 1'b1;
                alu_src_a = 1'b1;
                alu_src_b = 1'b1;
                mem_size  = funct3;
            end
            7'b0101111: begin // RV32A (LR.W / SC.W / AMO*.W)
                reg_write = 1'b1;
                is_amo    = 1'b1;
                alu_src_a = 1'b1;
                alu_src_b = 1'b1;
                mem_size  = 3'b010;
            end
            7'b1100011: begin // Branch
                alu_src_a = 1'b0;
                alu_src_b = 1'b1;
                branch_op = funct3;
            end
            7'b1101111: begin // JAL
                do_jump   = 1'b1;
                reg_write = 1'b1;
                alu_src_a = 1'b0;
                alu_src_b = 1'b1;
                wb_sel    = 2'b10;
            end
            7'b1100111: begin // JALR
                do_jump   = 1'b1;
                reg_write = 1'b1;
                alu_src_a = 1'b1;
                alu_src_b = 1'b1;
                wb_sel    = 2'b10;
            end
            7'b1110011: begin // SYSTEM
                case (funct3)
                    3'b000: begin
                        if (inst == 32'h3020_0073) begin
                            do_jump = 1'b1;
                            is_mret = 1'b1;
                        end else if (inst == 32'h1020_0073) begin
                            do_jump = 1'b1;
                            is_sret = 1'b1;
                        end else if (inst == 32'h0000_0073) begin
                            do_jump  = 1'b1;
                            is_ecall = 1'b1;
                        end else if (inst == 32'h1050_0073) begin
                            is_wfi = 1'b1;
                        end else if ((inst[31:25] == 7'b0001001) && (inst[11:7] == 5'd0)) begin
                            is_sfence_vma = 1'b1;
                        end
                    end
                    3'b001, 3'b101: begin
                        reg_write = 1'b1;
                        is_csr    = 1'b1;
                        csr_op    = 2'b01;
                        wb_sel    = 2'b11;
                    end
                    3'b010, 3'b110: begin
                        reg_write = 1'b1;
                        is_csr    = 1'b1;
                        csr_op    = 2'b10;
                        wb_sel    = 2'b11;
                    end
                    3'b011, 3'b111: begin
                        reg_write = 1'b1;
                        is_csr    = 1'b1;
                        csr_op    = 2'b11;
                        wb_sel    = 2'b11;
                    end
                    default: ;
                endcase
            end
            default: ;
        endcase
    end
endmodule
