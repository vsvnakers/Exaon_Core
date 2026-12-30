// One synchronous port. During a write the caller must discard q.
// The physical flow tiles the same port over masked 256x32 macros.
module x1_sram #(parameter int A=8, W=64)(
    input logic clk,
    input logic [A-1:0] ra,wa,
    input logic [W/8-1:0] bytes,
    input logic [W-1:0] d,
    output logic [W-1:0] q
);
    wire we=|bytes;
    wire [A-1:0] addr=we ? wa : ra;
`ifdef X1_NANGATE
    wire [W-1:0] mask;
    for(genvar i=0;i<W/8;i++) assign mask[i*8+:8]={8{bytes[i]}};
    macro_bank #(.A(A),.W(W)) ram(.clk,.en(1'b1),.we,.addr,.data(d),.mask,.q);
`else
    logic [W-1:0] rows[1<<A];
    always_ff @(posedge clk) begin
        if(!we) q<=rows[addr];
        for(int i=0;i<W/8;i++) if(bytes[i]) rows[addr][8*i+:8]<=d[8*i+:8];
    end
`endif
endmodule
