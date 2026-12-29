// Functional model for the OpenROAD adapter. Each write mask bit enables one bit.
module fakeram45_256x32(
    input clk, ce_in, we_in, input [7:0] addr_in,
    input [31:0] wd_in, w_mask_in, output reg [31:0] rd_out
);
    reg [31:0] words [0:255];
    always @(posedge clk) if (ce_in) begin
        if (we_in)
            words[addr_in] <= (words[addr_in] & ~w_mask_in) | (wd_in & w_mask_in);
        else
            rd_out <= words[addr_in];
    end
endmodule

module exn_data_bank_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg en;
    reg [9:0] addr;
    reg [3:0] we;
    reg [31:0] data;
    wire [31:0] small_q, large_q;
    exn_data_bank #(.ADDR_BITS(9)) bank4(clk, en, addr[8:0], we, data, small_q);
    exn_data_bank #(.ADDR_BITS(10)) bank8(clk, en, addr, we, data, large_q);

    task access(input enable, input [9:0] index, input [3:0] mask, input [31:0] word);
        begin
            en = enable;
            addr = index;
            we = mask;
            data = word;
            @(posedge clk); #1;
        end
    endtask

    integer i;
    initial begin
        // Same row in different macros. The smaller way aliases address bit 9.
        for (i = 0; i < 4; i = i + 1) begin
            access(1, {i[1:0], 8'hff}, 4'hf, 32'h11223340 + i);
            access(1, {i[1:0], 8'hff}, 4'h6, 32'haabbccdd);
        end
        for (i = 0; i < 4; i = i + 1) begin
            access(1, {i[1:0], 8'hff}, 0, 0);
            access(0, 0, 4'hf, 0);
            if (large_q !== 32'h11bbcc40 + i || small_q !== 32'h11bbcc42 + (i & 1))
                $fatal(1, "D-cache macro selection or write mask failed at bank %0d", i);
        end
        $display("PASS L1D macro depth selection, byte writes and disabled output hold");
        $finish;
    end
endmodule
