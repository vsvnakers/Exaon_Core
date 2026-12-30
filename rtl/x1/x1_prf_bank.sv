// Combinational reads, edge-triggered writes. Only one write reaches a
// production bank. The wider port parameters allow standalone PPA sweeps.
module x1_prf_bank #(
    parameter int ROW_BITS=4, READS=2, WRITES=1
)(
    input logic clk,rst,
    input logic [READS-1:0][ROW_BITS-1:0] ra,
    output logic [READS-1:0][63:0] data,
    input logic [WRITES-1:0] we,
    input logic [WRITES-1:0][ROW_BITS-1:0] wa,
    input logic [WRITES-1:0][63:0] wd
);
    localparam int ROWS=1<<ROW_BITS;
    logic [63:0] rows[ROWS];
    logic [ROWS-1:0] initialized;
    always_ff @(posedge clk) begin
        if(rst) initialized<='0;
        else for(int i=0;i<WRITES;i++) if(we[i]) begin
            rows[wa[i]]<=wd[i];
            initialized[wa[i]]<=1;
        end
    end
    for(genvar i=0;i<READS;i++) begin : read_ports
        assign data[i]=initialized[ra[i]] ? rows[ra[i]] : 64'b0;
    end
endmodule
