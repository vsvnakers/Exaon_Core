// Simulation-only model of the port assumptions in flows/openroad/macro_bank.sv.
// The Nangate45 package supplies LEF and Liberty, without an RTL memory model.
module fakeram45_256x32(
    input logic clk, ce_in, we_in,
    input logic [7:0] addr_in,
    input logic [31:0] wd_in, w_mask_in,
    output logic [31:0] rd_out
);
    logic [31:0] data[0:255];
    always_ff @(posedge clk) if (ce_in) begin
        if (we_in) data[addr_in] <= (data[addr_in] & ~w_mask_in) | (wd_in & w_mask_in);
        else rd_out <= data[addr_in];
    end
endmodule
