module cv (
    input logic clk, rst_n,
    output logic m_axi_awvalid, m_axi_wvalid, m_axi_bready, m_axi_arvalid, m_axi_rready, m_axi_wlast,
    input logic m_axi_awready, m_axi_wready, m_axi_bvalid, m_axi_arready, m_axi_rvalid, m_axi_rlast,
    output logic [4:0] m_axi_awid, m_axi_arid,
    input logic [4:0] m_axi_bid, m_axi_rid,
    output logic [63:0] m_axi_awaddr, m_axi_araddr,
    output logic [7:0] m_axi_awlen, m_axi_arlen,
    output logic [2:0] m_axi_awsize, m_axi_arsize,
    output logic [1:0] m_axi_awburst, m_axi_arburst,
    input logic [1:0] m_axi_bresp, m_axi_rresp,
    output logic [64-1:0] m_axi_wdata,
    output logic [64/8-1:0] m_axi_wstrb,
    input logic [64-1:0] m_axi_rdata
);
    wire arid,awid;
    longint unsigned timer;
    always @(posedge clk) timer<=rst_n ? timer+1 : 0;
    assign m_axi_arid={4'b0,arid};
    assign m_axi_awid={4'b0,awid};
`ifdef CLUSTER64
    `define EX_CORE dut.core
    exn_cluster64 #(
`else
    `define EX_CORE dut
    exn_axi64 #(
`endif
        .RESET_PC(64'h80000000)
`ifdef LOAD_BYPASS
        ,.LOAD_BYPASS(1'b1)
`endif
`ifdef NO_STREAM
        ,.NEXT_LINE(0)
`endif
`ifdef CACHE_BITS
        ,.L1_BITS(`CACHE_BITS)
`endif
`ifdef NO_PREDICT
        ,.PREDICT(0)
`endif
`ifdef NO_PREFETCH
        ,.PREFETCH(0)
`endif
    ) dut(
`ifdef CLUSTER64
        .dev_valid(1'b0),.dev_take(1'b0),.dev_line('0),.dev_ready(),.dev_rsp(),.dev_data(),.dev_error(),
`endif
        .clk(clk),.rst(!rst_n),.timer(timer),.mtip('0),.msip('0),.meip('0),.seip('0),
        .arid(arid),.awid(awid),.rid(m_axi_rid[0]),.bid(m_axi_bid[0]),
        .arprot(),.awprot(),.arlock(),.awlock(),.arcache(),.awcache(),.arqos(),.awqos(),
        .pc(),.priv(),.retire(),.dual(),.user_retire(),
        .awvalid(m_axi_awvalid),
        .wvalid(m_axi_wvalid),
        .bready(m_axi_bready),
        .arvalid(m_axi_arvalid),
        .rready(m_axi_rready),
        .wlast(m_axi_wlast),
        .awready(m_axi_awready),
        .wready(m_axi_wready),
        .bvalid(m_axi_bvalid),
        .arready(m_axi_arready),
        .rvalid(m_axi_rvalid),
        .rlast(m_axi_rlast),
        .awaddr(m_axi_awaddr),
        .araddr(m_axi_araddr),
        .awlen(m_axi_awlen),
        .arlen(m_axi_arlen),
        .awsize(m_axi_awsize),
        .arsize(m_axi_arsize),
        .awburst(m_axi_awburst),
        .arburst(m_axi_arburst),
        .bresp(m_axi_bresp),
        .rresp(m_axi_rresp),
        .wdata(m_axi_wdata),
        .wstrb(m_axi_wstrb),
        .rdata(m_axi_rdata));
`ifdef TRACE_ACT
    always @(posedge clk) if (`EX_CORE.cpu.priv_unit.fire && `EX_CORE.cpu.trap)
        $display("trap pc=%x priv=%x insn=%x cause=%x val=%x", `EX_CORE.cpu.trap_pc, `EX_CORE.priv, `EX_CORE.cpu.inst, `EX_CORE.cpu.trap_cause, `EX_CORE.cpu.priv_unit.tval);
`endif
`ifdef PROFILE
    // Follow the two mcycle reads in port.c, excluding boot and mailbox writes.
    bit measuring;
    longint unsigned pairs, branches, wrong, waiting, starved, redirects, loads, stores;
`ifdef PROFILE_FTQ
    longint unsigned fast_loads,load_use,buffered,deferred,held,lines,tage_hits,ras_hits;
    always @(posedge clk) if(measuring) begin
        if(`EX_CORE.fast_load) fast_loads<=fast_loads+1;
        if(`EX_CORE.cpu.load_use) load_use<=load_use+1;
        if(`EX_CORE.store_push) buffered<=buffered+1;
        if(`EX_CORE.cpu.defer && !`EX_CORE.cpu.memory_wait) deferred<=deferred+1;
        if(`EX_CORE.cpu.hold_wb) held<=held+1;
        if(m_axi_arvalid && m_axi_arready && (m_axi_arlen==3 || m_axi_arlen==7)) lines<=lines+1;
        if(`EX_CORE.cpu.ftq.train && `EX_CORE.cpu.ftq.trained[23] && `EX_CORE.cpu.ftq.trained_choice[2:1]!=0)
            tage_hits<=tage_hits+1;
        if(`EX_CORE.cpu.issue && `EX_CORE.cpu.pop && !`EX_CORE.cpu.wrong) ras_hits<=ras_hits+1;
    end
    final $display("fast_loads=%0d load_use=%0d buffered=%0d deferred=%0d held=%0d lines=%0d tage_matches=%0d returns_correct=%0d",
                    fast_loads,load_use,buffered,deferred,held,lines,tage_hits,ras_hits);
`endif
    always @(posedge clk) begin
        if (`EX_CORE.cpu.issue && `EX_CORE.cpu.op==7'h73 && `EX_CORE.cpu.inst[31:20]==12'hb00)
            measuring<=!measuring;
        if (measuring) begin
            if (`EX_CORE.cpu.issue && `EX_CORE.cpu.two && `EX_CORE.cpu.legal2) pairs<=pairs+1;
            if (`EX_CORE.cpu.issue && `EX_CORE.cpu.control) branches<=branches+1;
            if (`EX_CORE.cpu.issue && `EX_CORE.cpu.wrong) wrong<=wrong+1;
            if (`EX_CORE.cpu.flush) redirects<=redirects+1;
            if (`EX_CORE.cpu.memory_wait) waiting<=waiting+1;
            if (`EX_CORE.fetch && !`EX_CORE.if_ready) starved<=starved+1;
            if (`EX_CORE.cpu.issue && `EX_CORE.cpu.load) loads<=loads+1;
            if (`EX_CORE.cpu.issue && `EX_CORE.cpu.store) stores<=stores+1;
        end
    end
    final $display("pairs=%0d branches=%0d wrong=%0d redirects=%0d memory_wait=%0d fetch_empty=%0d loads=%0d stores=%0d",
                    pairs,branches,wrong,redirects,waiting,starved,loads,stores);
`endif
`ifdef X1_REFERENCE
    `include "flows/x1/trace.svh"
`endif
`undef EX_CORE
endmodule
