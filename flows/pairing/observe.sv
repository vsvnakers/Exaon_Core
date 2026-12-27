// Observe committed instructions, including the original length for bundle checks.
module pair_observer(input logic clk, rst, retire_valid, retire2_valid,
                     input logic [31:0] retire_pc, retire_inst, retire2_pc, retire2_inst);
    import "DPI-C" function void pair_retire(input int unsigned pc,
        input int unsigned inst, input int unsigned bytes);
    import "DPI-C" function void pair_finish();
    wire compressed = retire_inst[1:0] != 2'b11;
    wire [31:0] expanded;
    wire illegal;
    exn_rvc_dec decoder(.inst16(retire_inst[15:0]), .inst32(expanded), .illegal(illegal));
    wire compressed2 = retire2_inst[1:0] != 2'b11;
    wire [31:0] expanded2;
    wire illegal2;
    exn_rvc_dec decoder2(.inst16(retire2_inst[15:0]), .inst32(expanded2), .illegal(illegal2));
    always @(posedge clk) begin
        if (!rst && retire_valid) begin
            if (compressed && illegal) $fatal(1, "Bad compressed instruction at %h", retire_pc);
            pair_retire(retire_pc, compressed ? expanded : retire_inst, compressed ? 2 : 4);
        end
        if (!rst && retire2_valid) begin
            if (compressed2 && illegal2) $fatal(1, "Bad compressed instruction at %h", retire2_pc);
            pair_retire(retire2_pc, compressed2 ? expanded2 : retire2_inst, compressed2 ? 2 : 4);
        end
    end
    final pair_finish();
endmodule
bind exn_core pair_observer observer (.*);
