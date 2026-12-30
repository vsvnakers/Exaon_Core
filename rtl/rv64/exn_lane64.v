// Integer lane shared by both slots. Only slot zero enables M.
module exn_lane64(
    input [31:0] insn,
    input [63:0] pc,a,b,
    output reg legal,
    output jump,writes,load,store,divide,branch_taken,
    output [63:0] alu, div_a,div_b
);
    // Map OP-32 and OP-IMM-32 onto the common decoder. In RV64 shifts
    // bit 25 belongs to shamt, not funct7. Validate the original encoding.
    wire [6:0] op = insn[6:0];
    wire [2:0] f = insn[14:12];
    wire word_op = op == 7'h1b || op == 7'h3b;
    wire shift_imm = (op == 7'h13 || op == 7'h1b) && (f == 1 || f == 5);
    wire [31:0] normalized = insn & ~(word_op ? 32'h8 : shift_imm ? 32'h02000000 : 0);
    wire use_rs1, use_imm, m_ext;
    wire [3:0] ctrl;
    /* verilator lint_off PINCONNECTEMPTY */
    exn_decoder decode(
        .inst(normalized), .do_jump(jump), .reg_write(writes),
        .mem_read(load), .mem_write(store), .alu_ctrl(ctrl),
        .alu_src_a(use_rs1), .alu_src_b(use_imm), .is_m_ext(m_ext),
        .mem_size(), .branch_op(), .wb_sel(), .is_csr(), .csr_op(), .is_amo(),
        .is_mret(), .is_sret(), .is_sfence_vma(), .is_wfi(), .is_ecall()
    );
    /* verilator lint_on PINCONNECTEMPTY */
    wire [63:0] imm;
    exn_imm_gen #(.XLEN(64)) immed(word_op ? normalized : insn,imm);
    wire taken;
    exn_branch #(.XLEN(64)) branch(a,b,f,taken);

    wire zb;
    wire [63:0] zb_value;
`ifdef EXN_RV64_NO_B
    assign zb=0;
    assign zb_value=0;
`else
    exn_zb64 bitops(op,insn[31:25],insn[24:20],f,a,b,zb,zb_value);
`endif
    always @* begin
        case (op)
            7'h37,7'h17,7'h6f: legal = 1;
            7'h67: legal = f == 0;
            7'h63: legal = f != 2 && f != 3;
            7'h03: legal = f != 7;
            7'h23: legal = !f[2];
            7'h0f: legal = f == 0 || f == 1; // FENCE, no outstanding memory operations
            7'h33: legal = ctrl != 15;
            7'h3b: legal = m_ext ? (f == 0 || f[2]) :
                             ctrl != 15 && (f == 0 || f == 1 || f == 5);
            7'h13,7'h1b: legal = (!word_op || f == 0 || shift_imm) &&
                (!shift_imm || (normalized[31:25] == 0 ||
                                (f == 5 && normalized[31:25] == 7'h20)));
            default: legal = 0;
        endcase
        if(zb) legal=1;
    end

    wire [63:0] rhs = use_imm ? imm : b;
    wire [63:0] lhs_word = {{32{a[31] && ctrl == 7}},a[31:0]};
    wire [63:0] rhs_word = (ctrl == 2 || ctrl == 6 || ctrl == 7) ?
                           {59'b0,rhs[4:0]} : rhs;
    wire [63:0] raw;
    exn_alu #(.XLEN(64),.COMBINATIONAL_MUL(0)) execute(
        .src_a(word_op ? lhs_word : use_rs1 ? a : pc),
        .src_b(word_op ? rhs_word : rhs), .alu_ctrl(ctrl), .funct3(f),
        .is_m_ext(m_ext), .alu_out(raw)
    );
    assign divide = m_ext && f[2];
    assign div_a = word_op ? {{32{!f[0] && a[31]}},a[31:0]} : a;
    assign div_b = word_op ? {{32{!f[0] && b[31]}},b[31:0]} : b;
    assign branch_taken = op == 7'h63 && taken;
    assign alu = zb ? zb_value : word_op ? {{32{raw[31]}},raw[31:0]} : raw;
endmodule
