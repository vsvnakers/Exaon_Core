// Optional single-hart system. Only the boot ROM and memory are external.
// The core has one shared physical address register held through R or B.
// Local slaves consume AW and W together. External AW/W remain independent.
module exn_soc64 #(
    parameter [63:0] RESET_PC=64'h1000,
    parameter MTIME_DIV=250, UART_TX_CYCLES=0, LOAD_BYPASS=0
)(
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
    input [63:0] rdata,
    output tx_valid,rx_ready,
    output [7:0] tx_data,
    input rx_valid,
    input [7:0] rx_data,
    output [63:0] pc,
    output retire,dual,user_retire,
    output [1:0] priv
);
    wire uart=awaddr[63:3]==61'h2000000;
    wire plic=awaddr[63:26]==3;
    wire clint=awaddr[63:16]==48'h200;
    wire ext=!(uart || plic || clint);
    wire car,cr,caw,cw,cb;
    assign arvalid=ext && car;
    assign awvalid=ext && caw;
    assign wvalid=ext && cw;
    assign rready=ext && cr;
    assign bready=ext && cb;

    wire uar,ur,uaw,uw,ub,par,pr,paw,pw,pb;
    wire [1:0] urr,ubr,prr,pbr;
    wire [31:0] ud,pd;
    wire irq,meip,seip;
    wire [31:0] w32=awaddr[2] ? wdata[63:32] : wdata[31:0];
    wire [3:0] st32=awaddr[2] ? wstrb[7:4] : wstrb[3:0];
    exn_uart16550 #(.TX_CYCLES(UART_TX_CYCLES)) console(
        .clk(clk),.rst(rst),.arvalid(car && uart),.arready(uar),.araddr(araddr[31:0]),
        .rvalid(ur),.rready(cr),.rdata(ud),.rresp(urr),
        .awvalid(caw && uart),.awready(uaw),.awaddr(awaddr[31:0]),
        .wvalid(cw && uart),.wready(uw),.wdata(w32),.wstrb(st32),
        .bvalid(ub),.bready(cb),.bresp(ubr),.uart_irq(irq),
        .rx_valid(rx_valid),.rx_data(rx_data),.rx_ready(rx_ready),.tx_valid(tx_valid),.tx_data(tx_data));
    exn_plic interrupts(
        .clk(clk),.rst(rst),.arvalid(car && plic),.arready(par),.araddr(araddr[31:0]),
        .rvalid(pr),.rready(cr),.rdata(pd),.rresp(prr),
        .awvalid(caw && plic),.awready(paw),.awaddr(awaddr[31:0]),
        .wvalid(cw && plic),.wready(pw),.wdata(w32),.wstrb(st32),
        .bvalid(pb),.bready(cb),.bresp(pbr),.irq_src1(irq),.ext_irq_m(meip),.ext_irq_s(seip));

    // Single-hart CLINT with full-width atomic snapshots and byte strobes.
    reg msip,tr,tb;
    reg [63:0] mtime,mtimecmp,td;
    reg [31:0] prescale;
    wire tw=clint && caw && cw && !tb;
    wire [63:0] mask;
    genvar lane;
    generate for(lane=0;lane<8;lane=lane+1) begin : enables
        assign mask[8*lane+:8]={8{wstrb[lane]}};
    end endgenerate
    always @(posedge clk) begin
        if(rst) begin
            msip<=0; tr<=0; tb<=0; prescale<=0; mtime<=0; mtimecmp<=~64'b0;
        end else begin
            if(prescale==MTIME_DIV-1) begin prescale<=0; mtime<=mtime+1; end
            else prescale<=prescale+1;
            if(cr) tr<=0;
            if(cb) tb<=0;
            if(clint && car && !tr) begin
                tr<=1;
                case(araddr[15:3])
                    13'h0000: td<={63'b0,msip};
                    13'h0800: td<=mtimecmp;
                    13'h17ff: td<=mtime;
                    default: td<=0;
                endcase
            end
            if(tw) begin
                tb<=1;
                case(awaddr[15:3])
                    13'h0000: if(wstrb[0]) msip<=wdata[0];
                    13'h0800: mtimecmp<=(mtimecmp & ~mask) | (wdata & mask);
                    13'h17ff: mtime<=(mtime & ~mask) | (wdata & mask);
                    default: ;
                endcase
            end
        end
    end
`ifdef EXN_X1_SYSTEM
    x1_axi64 #(.RESET_PC(RESET_PC)
`ifdef EXN_X1_WIDE
        ,.W(8),.R(256),.P(256),.IQ(48),.BANK_BITS(4)
`endif
    ) core(
`else
    exn_axi64 #(.RESET_PC(RESET_PC),.LOAD_BYPASS(LOAD_BYPASS)) core(
`endif
        .clk(clk),.rst(rst),.araddr(araddr),.awaddr(awaddr),.wdata(wdata),.wstrb(wstrb),
        .arvalid(car),.rready(cr),.awvalid(caw),.wvalid(cw),.bready(cb),
        .arready(uart ? uar : plic ? par : clint ? !tr : arready),
        .rvalid(uart ? ur : plic ? pr : clint ? tr : rvalid),
        .awready(uart ? uaw : plic ? paw : clint ? cw && !tb : awready),
        .wready(uart ? uw : plic ? pw : clint ? caw && !tb : wready),
        .bvalid(uart ? ub : plic ? pb : clint ? tb : bvalid),
        .rdata(uart ? {2{ud}} : plic ? {2{pd}} : clint ? td : rdata),
        .rresp(uart ? urr : plic ? prr : clint ? 2'b0 : rresp),
        .bresp(uart ? ubr : plic ? pbr : clint ? 2'b0 : bresp),
        .arlen(arlen),.awlen(awlen),.arsize(arsize),.awsize(awsize),.arprot(arprot),.awprot(awprot),
        .arburst(arburst),.awburst(awburst),.wlast(wlast),.arid(arid),.awid(awid),
        .arlock(arlock),.awlock(awlock),.arcache(arcache),.awcache(awcache),.arqos(arqos),.awqos(awqos),
        .rlast(!ext || rlast),.rid(ext && rid),.bid(ext && bid),
        .timer(mtime),.mtip(mtime>=mtimecmp),.msip(msip),.meip(meip),.seip(seip),
        .pc(pc),.retire(retire),.dual(dual),.user_retire(user_retire),.priv(priv));
endmodule
