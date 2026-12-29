// Compare the adjacent-slot carry-save sum to independent byte-address
// arithmetic, including wraparound and negative J/B displacements.
module exn_slot2_target_tb;
    reg clk=0, rst=1, compressed;
    reg [31:0] pc, inst, offset, seed=32'hf51a62e8;
    wire [31:0] second = pc + (compressed ? 2 : 4);
    wire [31:0] target;
    wire taken;
    exn_bpu #(.INDEX_BITS(8),.ADJACENT(1)) dut(
        .clk,.rst,.flush(1'b0),.pred_inst(32'h13),.pred2_inst(inst),
        .pred_pc_hw(pc[31:1]),.pred2_pc_hw(second[31:1]),
        .first_compressed(compressed),.pred2_target(target),.pred2_taken(taken),
        .call_pending(1'b0),.call_in_ex(1'b0),.upd_valid(1'b0)
    );
    integer i;
    initial begin
        #1; clk=1; #1; rst=0;
        for (i=0; i<8192; i=i+1) begin
            compressed=i[0];
            pc=i<8 ? 32'hfffffff0 + 2*i : $random(seed) & 32'hfffffffe;
            if (i[1]) begin
                offset=$random(seed);
                offset={{12{offset[20]}},offset[19:1],1'b0};
                inst={offset[20],offset[10:1],offset[11],offset[19:12],5'b0,7'h6f};
            end else begin
                offset=$random(seed);
                offset={{20{offset[12]}},offset[11:1],1'b0};
                inst={offset[12],offset[10:5],13'b0,offset[4:1],offset[11],7'h63};
            end
            #1;
            if (target!==second+offset || taken!==(i[1] || offset[31]))
                $fatal(1,"slot 2 target pc=%h offset=%h target=%h",second,offset,target);
        end
        $display("PASS 8192 adjacent JAL/branch targets with 16/32-bit first slots");
        $finish;
    end
endmodule
