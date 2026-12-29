// Real GPU port routing, SLC reuse and AXI response backpressure.
module exn_warp_tb import exn_bus_pkg::*; ();
    bit clk,rst_n,valid,accept;
    logic ready,done;
    logic [31:0][31:0] address,result;
    logic [31:0] active,fault,stalls;
    logic [5:0] lines,unique_words;
    req_t gpu,s[4],mem;
    rsp_t gpu_rsp,p[4],mem_rsp;
    stats_t stats[4];
    logic [31:0] slc_hits;
    assign s[0]='0; assign s[1]='0; assign s[2]=gpu; assign s[3]='0;
    assign gpu_rsp=p[2];
    exn_warp_load dut(.*);
    exn_xbar #(.L2_BITS(0),.SLC_BITS(6),.PREFETCH(0)) fabric(
        .clk,.rst(!rst_n),.boost(1'b0),.s,.p,.mem,.mem_rsp,.stats,.slc_hits,
        .l2_hits(),.prefetched());
    int cycle=0,reads=0;
    logic [31:0] source;
    logic [1:0] beat;
    bit sending,inject;
    function automatic logic [31:0] value(input logic [31:0] a);
        value=a^32'hf987a123;
    endfunction
    task automatic tick;
        mem_rsp='0;
        mem_rsp.arready=!sending && cycle%3==1;
        mem_rsp.rvalid=sending && cycle%5!=2;
        mem_rsp.rlast=beat==3; mem_rsp.rid=7'h21;
        mem_rsp.rdata=value(source+4*int'(beat));
        mem_rsp.rresp=inject && beat==2 ? 2 : 0;
        #1;
        if (mem.arvalid && mem_rsp.arready) begin
            if (mem.ar.id!=7'h21 || mem.ar.len!=3 || mem.ar.size!=2 || mem.ar.addr[3:0]!=0)
                $fatal(1,"bad GPU burst");
            reads++; beat=0; source=mem.ar.addr; sending=1;
        end
        if (mem.rready && mem_rsp.rvalid) begin
            if (beat==3) sending=0;
            beat++;
        end
        #1; clk=1; #1; clk=0; #1;
        if (++cycle>3000) $fatal(1,"timeout");
    endtask
    task automatic gather(input int base,stride,mask,n,words,errors,external_reads);
        int start,before_reads;
        start=cycle; before_reads=reads;
        if (!ready) $fatal(1,"busy");
        active=mask;
        for (int i=0;i<32;i++) address[i]=base+i*stride;
        valid=1; tick(); valid=0; address='0; active=0;
        while (!done) tick();
        repeat (3) tick();
        if (!done || ready || fault!=errors || int'(lines)!=n || int'(unique_words)!=words ||
            reads-before_reads!=external_reads)
            $fatal(1,"fault=%x lines=%d distinct=%d external=%d",fault,lines,unique_words,reads-before_reads);
        for (int i=0;i<32;i++) if (mask[i] && !fault[i] && result[i]!==value(base+i*stride))
            $fatal(1,"lane %d",i);
        $display("stride=%0d lines=%0d unique=%0d memory=%0d stalls=%0d cycles=%0d",
            stride,lines,unique_words,reads-before_reads,stalls,cycle-start-3);
        accept=1; tick(); accept=0;
    endtask
    initial begin
        tick(); rst_n=1;
        gather('h80000000,4,-1,8,32,0,8);
        gather('h80000000,4,-1,8,32,0,0);
        if (slc_hits!=8) $fatal(1,"missing shared hits");
        gather('h80000200,0,-1,1,1,0,1);
        gather('h80001000,16,-1,32,32,0,32);
        gather('h8000200c,4,15,2,4,0,2);
        gather('h83fffff8,4,15,1,2,12,1);
        gather('h41000000,4,-1,0,0,-1,0);
        gather('h80000002,4,1,0,0,1,0);
        gather(0,0,0,0,0,0,0);
        inject=1; gather('h80003000,0,7,1,1,7,1);
        inject=0; gather('h80003000,0,7,1,1,0,1);
        $display("PASS masked gather, broadcast, SLC hit, fault isolation and retry");
        $finish;
    end
endmodule
