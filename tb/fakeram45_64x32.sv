// Simulation model for the 64-set system profile. The Nangate45 kit
// provides timing and geometry, so we model the synchronous port here.
module fakeram45_64x32(
    input logic clk, ce_in, we_in,
    input logic [5:0] addr_in,
    input logic [31:0] wd_in, w_mask_in,
    output logic [31:0] rd_out
);
    logic [31:0] data[0:63];
    always_ff @(posedge clk) if (ce_in) begin
        if (we_in) data[addr_in] <= (data[addr_in] & ~w_mask_in) | (wd_in & w_mask_in);
        else rd_out <= data[addr_in];
    end
endmodule
