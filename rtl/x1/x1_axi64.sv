// Single-hart RV64 top. AXI4 master with aligned INCR line reads, 64-bit little-endian beats.
// RAM must have a single writer. AXI exclusive transactions and snoops are absent.
module x1_axi64 #(parameter [63:0] RESET_PC=64'h1000, parameter W=2, R=16, P=64, IQ=6, BANK_BITS=2)(
    input clk,rst,
    output [63:0] araddr,awaddr,wdata,
    output [7:0] wstrb,
    output arvalid,rready,awvalid,wvalid,bready,
    input arready,rvalid,awready,wready,bvalid,
    output [7:0] arlen,awlen,
    output [2:0] arsize,awsize,arprot,awprot,
    output [1:0] arburst,awburst,
    output wlast,arid,awid,arlock,awlock,
    output [3:0] arcache,awcache,arqos,awqos,
    input rlast,rid,bid,
    input [1:0] rresp,bresp,
    input [63:0] rdata,timer,
    input mtip,msip,meip,seip,
    output [63:0] pc,
    output retire,dual,user_retire,
    output [1:0] priv
);

    // The bring-up profile uses the same rename/issue/commit engine as
    // wide builds, with one ordered, translated LSU and a 16 KiB VIPT L1.
    wire [3:0] commits /* verilator public_flat_rd */;
    x1_pkg::decode_t retired[W];
    wire io_read,read_code;
    wire [63:0] write_address;
    wire [3:0] exception;
    wire take_irq;
    wire [63:0] fault_pc;
    x1_core #(.W(W),.R(R),.P(P),.IQ(IQ),.LD(1),.ST(1),.MUL(1),.M(4),
        .BANK_BITS(BANK_BITS),.RESET_PC(RESET_PC),.BASE(64'h80000000),.LIMIT(64'h88000000),
        .INDEX(6),.PREFETCH(0),.ADVANCED(0),.TRACE_VALUES(0)) cpu(
        .clk,.rst,.irq(meip),.mtip,.msip,.seip,.priv,.timer,.io_read,.read_code,
        .araddr,.arlen,.arsize,.arvalid,.rready,.arready,.rvalid,.rdata,.rlast,
        .rid({4'b0,rid}),.rresp,.awaddr(write_address),.awsize,.awvalid,.awready,
        .wdata,.wstrb,.wvalid,.wready,.bvalid,.bready,.bid({4'b0,bid}),.bresp,
        .commits,.retired,.exception,.take_irq,.fault_pc,
        .values(),.addresses(),.issued(),.replay(),.reordered(),.missed(),.branch(),
        .conflict(),.forwarded(),.outstanding(),.folded(),.occupancy());
    // The local SoC uses a common MMIO selector. No writes overlap a device read.
    assign awaddr=io_read ? araddr : awvalid || wvalid || bready ? write_address : 0;
    assign arburst=1;
    assign awburst=1;
    assign awlen=0;
    assign wlast=1;
    assign {arid,awid,arlock,awlock,arqos,awqos}=0;
    assign arcache=arlen==7 ? 4'b0010 : 0;
    assign awcache=0;
    assign arprot={read_code,2'b0};
    assign awprot=0;
    assign pc=retired[0].pc;
    assign retire=commits!=0;
    assign dual=commits>=2;
    assign user_retire=priv==0 && retire;
`ifdef X1_TRACE_SYSTEM
    always @(posedge clk) if(!rst) begin
        if(exception!=0 || take_irq)
            $display("trap pc=%h cause=%d irq=%d addr=%h priv=%d",fault_pc,exception,take_irq,cpu.tval,priv);
        if(retire && $test$plusargs("trace")) $display("pc=%h i=%h",pc,retired[0].ins);
    end
`endif
endmodule
