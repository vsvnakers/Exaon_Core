// RV64IMC integer bring-up. Fetch supplies a 32-bit window at a halfword PC.
// A data handshake completes one access to the aligned 8-byte beat.
module exn_core64 #(
    parameter [63:0] RESET_PC = 64'h80000000
)(
    input clk, rst,
    output fetch_valid,
    output reg [63:0] pc,
    input fetch_ready,
    input [31:0] fetch_data,
    output data_valid,
    output [63:0] data_addr, data_wdata,
    output [7:0] data_wstrb,
    output [1:0] data_size,
    input data_ready,
    input [63:0] data_rdata,
    output reg halted,
    output reg [3:0] cause,
    output [63:0] debug_a0
);
    localparam FETCH=0, EXEC=1, DIVIDE=2;
    reg [1:0] state;
    reg [31:0] insn;
    reg short_insn, bad_encoding;
    wire [31:0] expanded;
    wire illegal_c;
    exn_rvc_dec #(.XLEN(64)) rvc(fetch_data[15:0],expanded,illegal_c);
    wire compressed = fetch_data[1:0] != 3;
    assign fetch_valid = !rst && !halted && state == FETCH;

    // Map OP-32 and OP-IMM-32 onto the common decoder. In RV64 shifts
    // bit 25 belongs to shamt, not funct7. Validate the original encoding.
    wire [6:0] op = insn[6:0];
    wire [2:0] f = insn[14:12];
    wire word_op = op == 7'h1b || op == 7'h3b;
    wire shift_imm = (op == 7'h13 || op == 7'h1b) && (f == 1 || f == 5);
    wire [31:0] normalized = insn & ~(word_op ? 32'h8 : shift_imm ? 32'h02000000 : 0);
    wire jump, writes, load, store, use_rs1, use_imm, m_ext;
    wire [3:0] ctrl;
    /* verilator lint_off PINCONNECTEMPTY */
    exn_decoder decode(
        .inst(normalized), .do_jump(jump), .reg_write(writes),
        .mem_read(load), .mem_write(store), .alu_ctrl(ctrl),
        .alu_src_a(use_rs1), .alu_src_b(use_imm), .is_m_ext(m_ext),
        .mem_size(), .branch_op(), .wb_sel(), .is_csr(), .csr_op(), .is_amo(),
        .is_mret(), .is_sret(), .is_sfence_vma(), .is_wfi(), .is_ecall()
    );
    wire [63:0] a,b,imm;
    reg wb;
    reg [4:0] rd;
    reg [63:0] result;
    exn_regfile #(.XLEN(64)) regs(
        .clk(clk), .wen(wb && !rst), .waddr(rd), .wdata(result),
        .raddr1(insn[19:15]), .raddr2(insn[24:20]), .rdata1(a), .rdata2(b),
        .wen2(1'b0), .waddr2(5'b0), .wdata2(64'b0),
        .raddr3(5'b0), .raddr4(5'b0), .rdata3(), .rdata4(), .debug_a0(debug_a0)
    );
    /* verilator lint_on PINCONNECTEMPTY */
    exn_imm_gen #(.XLEN(64)) immed(word_op ? normalized : insn,imm);
    wire taken;
    exn_branch #(.XLEN(64)) branch(a,b,f,taken);

    reg legal;
    always @* begin
        case (op)
            7'h37,7'h17,7'h6f: legal = 1;
            7'h67: legal = f == 0;
            7'h63: legal = f != 2 && f != 3;
            7'h03: legal = f != 7;
            7'h23: legal = !f[2];
            7'h0f: legal = f == 0; // FENCE, no outstanding memory operations
            7'h33: legal = ctrl != 15;
            7'h3b: legal = m_ext ? (f == 0 || f[2]) :
                             ctrl != 15 && (f == 0 || f == 1 || f == 5);
            7'h13,7'h1b: legal = (!word_op || f == 0 || shift_imm) &&
                (!shift_imm || (normalized[31:25] == 0 ||
                                (f == 5 && normalized[31:25] == 7'h20)));
            default: legal = 0;
        endcase
    end

    wire [63:0] rhs = use_imm ? imm : b;
    wire [63:0] lhs_word = {{32{a[31] && ctrl == 7}},a[31:0]};
    wire [63:0] rhs_word = (ctrl == 2 || ctrl == 6 || ctrl == 7) ?
                           {59'b0,rhs[4:0]} : rhs;
    wire [63:0] alu;
    exn_alu #(.XLEN(64),.COMBINATIONAL_MUL(1)) execute(
        .src_a(word_op ? lhs_word : use_rs1 ? a : pc),
        .src_b(word_op ? rhs_word : rhs), .alu_ctrl(ctrl), .funct3(f),
        .is_m_ext(m_ext), .alu_out(alu)
    );
    wire divide = m_ext && f[2];
    wire div_done;
    wire [63:0] quotient;
    exn_div #(.XLEN(64)) divider(
        .clk(clk), .rst(rst), .flush(1'b0),
        .start(state == EXEC && divide && !halted && legal && !bad_encoding),
        .operand_a(word_op ? {{32{!f[0] && a[31]}},a[31:0]} : a),
        .operand_b(word_op ? {{32{!f[0] && b[31]}},b[31:0]} : b),
        .div_op(f[1:0]), .done(div_done), .result(quotient)
    );

    assign data_addr = alu;
    assign data_size = f[1:0];
    wire [7:0] lanes = 8'hff >> (8 - (1 << data_size));
    wire misaligned = (load || store) && |(alu[2:0] & ((3'd1 << data_size) - 1'b1));
    assign data_valid = !rst && !halted && state == EXEC && legal &&
                        !bad_encoding && !misaligned && (load || store);
    assign data_wstrb = data_valid && store ? lanes << alu[2:0] : 0;
    assign data_wdata = b << {alu[2:0],3'b0};
    wire [63:0] bytes_in = data_rdata >> {alu[2:0],3'b0};
    reg [63:0] loaded;
    always @* begin
        case (data_size)
            0: loaded = {{56{!f[2] && bytes_in[7]}},bytes_in[7:0]};
            1: loaded = {{48{!f[2] && bytes_in[15]}},bytes_in[15:0]};
            2: loaded = {{32{!f[2] && bytes_in[31]}},bytes_in[31:0]};
            default: loaded = bytes_in;
        endcase
    end

    wire [63:0] sequential_pc = pc + (short_insn ? 2 : 4);
    wire [63:0] value = divide ? quotient : alu;
    always @(posedge clk) begin
        wb <= 0;
        if (rst) begin
            pc <= RESET_PC;
            state <= FETCH;
            halted <= 0;
            cause <= 0;
        end else if (!halted) begin
            if (state == FETCH) begin
                if (fetch_ready) begin
                    insn <= compressed ? expanded : fetch_data;
                    short_insn <= compressed;
                    bad_encoding <= compressed && illegal_c;
                    state <= EXEC;
                end
            end else if (bad_encoding || !legal || misaligned) begin
                halted <= 1;
                cause <= bad_encoding ? 2 : insn == 32'h00100073 ? 3 :
                         insn == 32'h00000073 ? 11 : !legal ? 2 : store ? 6 : 4;
            end else if (divide && !div_done) begin
                state <= DIVIDE;
            end else if (!data_valid || data_ready) begin
                wb <= writes;
                rd <= insn[11:7];
                result <= jump ? sequential_pc : load ? loaded :
                          word_op ? {{32{value[31]}},value[31:0]} : value;
                pc <= jump || (op == 7'h63 && taken) ? {alu[63:1],1'b0} : sequential_pc;
                state <= FETCH;
            end
        end
    end
endmodule
