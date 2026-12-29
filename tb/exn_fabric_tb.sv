// Directed AXI channel checks, independent of CPU instruction sequencing.
module exn_fabric_tb import exn_bus_pkg::*; #(parameter bit TWO_WAY=0) ();
    logic clk=0,rst=1,boost=0;
    req_t [3:0] drive;
    req_t s[4];
    req_t m;
    // Explicit driver event for Verilator 5.020. Direct timed writes to
    // unpacked struct arrays do not reliably wake its combinational logic.
    bit toggle=0;
    always @(toggle) begin
        s[0]=drive[0]; s[1]=drive[1]; s[2]=drive[2]; s[3]=drive[3];
    end
    task automatic settle;
        toggle=!toggle; #1;
    endtask
    rsp_t p[4],q;
    stats_t stats[4];
    logic [31:0] l2_hits,slc_hits,prefetched;
    localparam logic [31:0] A=32'h80000120, B=32'h80100000;
    exn_fabric #(.L2_BITS(5),.SLC_BITS(6),.SLC_TWO_WAY(TWO_WAY),.PREFETCH(1)) dut(.*);
    task automatic tick;
        settle(); #1; clk=1; #2; clk=0; #2;
    endtask
    task automatic start_read(input int i, input logic [31:0] addr, input bit hit);
        req_t req;
        req=drive[i];
        req.ar.addr=addr; req.ar.len=3; req.ar.size=2; req.ar.id=6;
        req.arvalid=1;
        drive[i]=req;
        settle();
        if (p[i].arready) $fatal(1,"no synchronous lookup");
        tick();
        if (!p[i].arready || m.arvalid==hit)
            $fatal(1,"unexpected ready/hit at %x",addr);
        if (!hit && (m.ar.id!={i[2:0],4'd6} || m.ar.addr!=addr))
            $fatal(1,"wrong AR %x id=%x",m.ar.addr,m.ar.id);
        tick();
        drive[i].arvalid=0;
    endtask
    task automatic supply(input int i, input int base, input int k, input bit fault);
        q.rvalid=1; q.rid={i[2:0],4'd6}; q.rlast=k==3;
        q.rdata=base+k; q.rresp=fault ? 2 : 0;
        settle();
        if (!m.rready || !p[i].rvalid || p[i].rid!=6 || p[i].rdata!=q.rdata ||
            p[i].rresp!=q.rresp || p[i].rlast!=q.rlast) $fatal(1,"lost R beat");
        tick(); q.rvalid=0; q.rresp=0;
    endtask
    task automatic replay(input int i,input int base);
        for (int k=0;k<4;k++) begin
            drive[i].rready=0;
            repeat(2) begin
                tick();
                if (!p[i].rvalid || p[i].rdata!=base+k || p[i].rlast!=(k==3) ||
                    p[i].rid!=6 || p[i].rresp!=0) $fatal(1,"stalled hit changed");
            end
            drive[i].rready=1; tick();
        end
        if (p[i].rvalid) $fatal(1,"extra R beat");
    endtask
    task automatic store(input int i,input logic [31:0] addr);
        // Accept W before AW, delay and backpressure B.
        req_t req;
        req=drive[i];
        req.aw.addr=addr; req.aw.size=2; req.aw.id=5; req.awvalid=1;
        req.wvalid=1; req.wlast=1; req.wstrb=15;
        drive[i]=req;
        q.awready=0; q.wready=1; settle();
        if (!p[i].wready || !m.awvalid || !m.wvalid) $fatal(1,"W before AW");
        tick(); drive[i].wvalid=0; q.awready=1; settle();
        if (m.aw.id!={i[2:0],4'd5} || !m.awvalid || m.wvalid) $fatal(1,"locked AW");
        tick(); drive[i].awvalid=0; q.bvalid=1; q.bid={i[2:0],4'd5}; q.bresp=2; settle();
        if (m.bready || !p[i].bvalid || p[i].bid!=5 || p[i].bresp!=2) $fatal(1,"B stall");
        tick(); drive[i].bready=1; tick(); drive[i].bready=0; q.bvalid=0;
    endtask
    initial begin
        q='0; q.arready=1;
        for (int i=0;i<4;i++) begin drive[i]='0; drive[i].rready=1; end
        tick(); rst=0;
        start_read(0,A,0);
        start_read(2,B,0);
        for (int k=0;k<4;k++) supply(2,100,k,0);
        // Another port can hit the shared cache while CPU miss is pending.
        start_read(3,B,1); replay(3,100);
        for (int k=0;k<4;k++) supply(0,200,k,k==1);
        start_read(0,A,0);
        supply(0,300,0,0);
        store(3,A+4);
        for (int k=1;k<4;k++) supply(0,300,k,0);
        start_read(0,A,0);
        for (int k=0;k<4;k++) supply(0,400,k,0);
        start_read(0,A,1); replay(0,400);
        // Bit 5 of the line folds into bit 2 for a 32-line L2.
        // A disjoint DMA write at that index must leave the tag intact.
        store(1,A^32'h240);
        start_read(0,A,1); replay(0,400);
        if (l2_hits!=2) $fatal(1,"DMA alias evicted an unrelated line");
        store(2,A);
        start_read(0,A,0);
        for (int k=0;k<4;k++) supply(0,500,k,0);
        // A stalled, uncached NPU transfer must retain priority over CPU.
        q.arready=0; drive[3].arvalid=1; drive[3].ar.addr=32'h40000000;
        tick(); boost=1; drive[0].arvalid=1;
        repeat(4) begin
            tick();
            if (!m.arvalid || m.ar.id!=7'h36 || m.ar.addr!=32'h40000000) $fatal(1,"AR changed");
        end
        q.arready=1; tick(); drive[3].arvalid=0;
        supply(3,600,0,0);
        supply(3,600,1,0);
        drive[0].arvalid=0;
        supply(3,600,2,0);
        supply(3,600,3,0);
        repeat(2) tick(); // drain remaining CPU replay beats
        if (slc_hits!=1 || l2_hits!=3 || stats[3].stalls<4) $fatal(1,"counters");
        // A trained stream must stop at the last line of a 4 KiB page.
        for (int j=0;j<3;j++) begin
            start_read(0,32'h80000fd0+16*j,0);
            for (int k=0;k<4;k++) supply(0,700+4*j,k,0);
        end
        repeat(3) tick();
        if (prefetched!=0) $fatal(1,"prefetch crossed a page");
        start_read(0,32'h80001000,0);
        for (int k=0;k<4;k++) supply(0,800,k,0);
        if (prefetched!=1 || !dut.busy[4] || dut.lines[4]!=28'h8000101)
            $fatal(1,"no sequential prefetch");
        // The prefetch can remain outstanding while CPU reuses a private line.
        start_read(0,32'h80001000,1); replay(0,800);
        q.rid=7'h40; q.rvalid=1;
        for (int k=0;k<4;k++) begin
            q.rdata=900+k; q.rlast=k==3; settle();
            if (!m.rready || p[0].rvalid) $fatal(1,"prefetch leaked to CPU");
            tick();
        end
        q.rvalid=0;
        start_read(0,32'h80001010,1); replay(0,900);
        $display("PASS stream boundary, demand under prefetch, prefetched payload");
        $display("PASS hit under miss, ID routing, stalled channels, conflicting fill and error rejection");
        // Address bit 10 folds onto bit 6 in this small L3. Alternate two
        // colliding lines between GPU/NPU, bypassing the CPU L2 entirely.
        rst=1; tick(); rst=0;
        for (int n=0;n<16;n++) begin
            start_read(2+n%2,n%2==0 ? A : A^32'h440,TWO_WAY && n>=2);
            if (TWO_WAY && n>=2) replay(2+n%2,1000+10*(n%2));
            else for (int k=0;k<4;k++) supply(2+n%2,1000+10*(n%2),k,0);
        end
        if (slc_hits!=(TWO_WAY ? 14 : 0)) $fatal(1,"conflict hits %d",slc_hits);
        $display("PASS alternating GPU/NPU aliases two_way=%d hits=%0d/16",TWO_WAY,slc_hits);
        if (TWO_WAY) begin
            store(1,A);
            start_read(3,A^32'h440,1); replay(3,1010);
            start_read(2,A,0);
            for (int k=0;k<4;k++) supply(2,1100,k,0);
            start_read(3,A,1); replay(3,1100);
            store(1,A^32'h440);
            start_read(2,A^32'h440,0);
            for (int k=0;k<4;k++) supply(2,1200,k,0);
            start_read(3,A^32'h440,1); replay(3,1200);
            $display("PASS DMA invalidates both ways independently");
        end
        $finish;
    end
endmodule
