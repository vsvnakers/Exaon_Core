// Match the shared LP64 harness. Instrumentation is outside the DUT.
module cv import x1_pkg::*; #(
    parameter int W=4, R=64, P=128, IQ=32, LD=2, ST=1, MUL=1, LQ=24, SQ=16, INDEX=8,
    parameter bit CLUSTER=0, SPECULATE=1, PAIR_DEP=1,
    parameter bit ADVANCED=1, PREDICT=1, FOLD=1, PREFETCH=1
)(
    input logic clk,rst_n,
    output logic m_axi_awvalid,m_axi_wvalid,m_axi_bready,m_axi_arvalid,m_axi_rready,m_axi_wlast,
    input logic m_axi_awready,m_axi_wready,m_axi_bvalid,m_axi_arready,m_axi_rvalid,m_axi_rlast,
    output logic [4:0] m_axi_awid,m_axi_arid,
    input logic [4:0] m_axi_bid,m_axi_rid,
    output word_t m_axi_awaddr,m_axi_araddr,
    output logic [7:0] m_axi_awlen,m_axi_arlen,
    output logic [2:0] m_axi_awsize,m_axi_arsize,
    output logic [1:0] m_axi_awburst,m_axi_arburst,
    input logic [1:0] m_axi_bresp,m_axi_rresp,
    output word_t m_axi_wdata,
    output logic [7:0] m_axi_wstrb,
    input word_t m_axi_rdata,
    input logic irq,
`ifdef X1_DEVICE_TEST
    input logic dev_valid,dev_take,
    input logic [63:6] dev_line,
    output logic dev_ready,dev_rsp,dev_error,
    output logic [511:0] dev_data,
`endif
    output logic [3:0] commits,
    output word_t pc[W],values[W],addresses[W],
    output ins_t ins[W],
    output logic [3:0] exception,issued,
    output word_t fault_pc,
    output logic replay,take_irq,reordered,missed,branch,conflict,forwarded,
    output logic [7:0] outstanding,
    output logic [3:0] folded,
    output logic [15:0] occupancy,
    output word_t fetch_pc,head_pc
);
    word_t timer;
    always_ff @(posedge clk) timer<=rst_n ? timer+1'b1 : 0;
    decode_t retired[W];
    for(genvar j=0;j<W;j++) begin
        assign pc[j]=retired[j].pc;
        assign ins[j]=retired[j].ins;
    end
    assign fetch_pc=dut.fetch_pc;
    assign head_pc=dut.rob[dut.h].u.pc;
    assign m_axi_awid=0; assign m_axi_arid=0;
    assign m_axi_arlen=7; assign m_axi_arsize=3; assign m_axi_arburst=1;
    assign m_axi_awlen=0; assign m_axi_awburst=1; assign m_axi_wlast=1;
    logic arvalid,arready,rready,rvalid,rlast,awvalid,awready,wvalid,wready;
    word_t araddr,rdata;
    logic [1:0] rresp;
    logic [4:0] rid;
`ifdef X1_OUTER
    /* verilator lint_off PINCONNECTEMPTY */
`ifdef X1_DEVICE_TEST
    x1_outer #(.L2_BITS(8),.L3_BITS(10)) outer(.clk,.rst(!rst_n),
        .dev_valid,.dev_take,.dev_line,.dev_ready,.dev_rsp,.dev_error,.dev_data,
`else
    x1_outer outer(.clk,.rst(!rst_n),
        .dev_valid(1'b0),.dev_take(1'b0),.dev_line(58'b0),
        .dev_ready(),.dev_rsp(),.dev_error(),.dev_data(),
`endif
        .cpu_ar(arvalid),.cpu_arready(arready),.cpu_araddr(araddr),
        .cpu_rready(rready),.cpu_rvalid(rvalid),.cpu_rdata(rdata),.cpu_rresp(rresp),.cpu_last(rlast),
        .cpu_aw(awvalid),.cpu_awready(awready),.cpu_w(wvalid),.cpu_wready(wready),
        .cpu_bready(m_axi_bready),.bvalid(m_axi_bvalid),.awaddr(m_axi_awaddr),
        .arvalid(m_axi_arvalid),.arready(m_axi_arready),.araddr(m_axi_araddr),
        .rvalid(m_axi_rvalid),.rready(m_axi_rready),.rdata(m_axi_rdata),.rlast(m_axi_rlast),
        .rid(m_axi_rid),.rresp(m_axi_rresp),.awvalid(m_axi_awvalid),.awready(m_axi_awready),
        .wvalid(m_axi_wvalid),.wready(m_axi_wready));
    /* verilator lint_on PINCONNECTEMPTY */
    assign rid=0;
`else
    assign m_axi_arvalid=arvalid; assign arready=m_axi_arready; assign m_axi_araddr=araddr;
    assign rvalid=m_axi_rvalid; assign m_axi_rready=rready; assign rdata=m_axi_rdata;
    assign rlast=m_axi_rlast; assign rid=m_axi_rid; assign rresp=m_axi_rresp;
    assign m_axi_awvalid=awvalid; assign awready=m_axi_awready;
    assign m_axi_wvalid=wvalid; assign wready=m_axi_wready;
`endif
    x1_core #(.INDEX(INDEX),.W(W),.R(R),.P(P),.IQ(IQ),.LD(LD),.ST(ST),.MUL(MUL),.LQ(LQ),.SQ(SQ),
        .CLUSTER(CLUSTER),.PAIR_DEP(PAIR_DEP),.SPECULATE(SPECULATE),.ADVANCED(ADVANCED),.PREDICT(PREDICT),.FOLD(FOLD),.PREFETCH(PREFETCH)) dut(
        .rst(!rst_n),.awaddr(m_axi_awaddr),.awsize(m_axi_awsize),
        .wdata(m_axi_wdata),.wstrb(m_axi_wstrb),.bvalid(m_axi_bvalid),.bready(m_axi_bready),
        .bresp(m_axi_bresp),.bid(m_axi_bid),.*);
endmodule
