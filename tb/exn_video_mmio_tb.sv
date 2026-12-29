// The CPU issues one read and one write at a time, using ID zero.
module exn_video_mmio_tb import exn_bus_pkg::*; ();
    bit clk,rst_n;
    req_t cpu,ext;
    rsp_t rsp,reply;
    logic [2:0] keys;
    exn_video_mmio dut(.*,.mode(2'd3),.pixel_ready(1'b1),.pixel_valid(),
        .pixels(),.sof(),.eol(),.eof());
    task automatic tick;
        #1; clk=1; #1; clk=0; #1;
    endtask
    task automatic check_local;
        #1;
        if (ext.arvalid || ext.awvalid || ext.wvalid) $fatal(1,"local access escaped");
    endtask
    initial begin
        cpu='0; reply='0; tick(); rst_n=1;
        // Early W can be forwarded only toward a target that has accepted AW.
        cpu.wvalid=1; cpu.wlast=1; cpu.wdata=2; cpu.wstrb=15;
        #1; if (rsp.wready) $fatal(1,"accepted early W");
        tick();
        cpu.awvalid=1; cpu.aw.addr='h41003010; cpu.aw.size=2;
        cpu.arvalid=1; cpu.ar.addr='h41003004; cpu.ar.size=2; keys=3;
        check_local();
        if (!rsp.awready || !rsp.arready || rsp.wready) $fatal(1,"address handshake");
        tick();
        cpu.awvalid=0; cpu.arvalid=0; keys=1;
        check_local();
        if (!rsp.wready) $fatal(1,"W not accepted");
        tick(); cpu.wvalid=0;
        repeat (4) begin
            check_local();
            if (!rsp.bvalid || !rsp.rvalid || rsp.rdata!=3 || rsp.rresp!=0 ||
                rsp.bresp!=0 || !rsp.rlast) $fatal(1,"held local response");
            tick();
        end
        cpu.bready=1; cpu.rready=1; tick();
        if (rsp.bvalid || rsp.rvalid) $fatal(1,"handshake not cleared");
        cpu.awvalid=1; cpu.aw.addr='h41003014;
        cpu.arvalid=1; cpu.ar.addr='h4100302c;
        tick(); cpu.arvalid=0; cpu.awvalid=0; cpu.wvalid=1; cpu.wstrb=3;
        check_local();
        if (rsp.rresp!=2 || !rsp.rvalid) $fatal(1,"bad read accepted");
        tick(); cpu.wvalid=0;
        if (rsp.bresp!=2 || !rsp.bvalid) $fatal(1,"partial command accepted");
        tick();
        cpu.ar.addr='h41004000; cpu.arvalid=1;
        cpu.aw.addr='h10010000; cpu.awvalid=1; cpu.wvalid=1;
        reply.arready=1; reply.awready=1; reply.wready=1;
        #1;
        if (ext!==cpu || rsp!==reply) $fatal(1,"non-local request changed");
        $display("PASS independent display read/write responses, strobes and address routing");
        $finish;
    end
endmodule
