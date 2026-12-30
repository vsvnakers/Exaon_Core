// Directed tests for physical register ports and the banked L1 data RAM.
module x1_banks_tb;
    import x1_pkg::*;
    logic clk=0,rst=1;
    logic [15:0] request,grant,forward,we;
    logic [7:0] tag[16],dest[16];
    word_t value[16],data[16];
    x1_prf prf(.*);

    localparam word_t BASE=64'h80000000;
    logic [2:0] load,hit,joined;
    logic fetch=0,invalidate=0,ihit,ierror;
    word_t fetch_pc=BASE,fetch_next=BASE;
    logic [511:0] instruction;
    word_t addr[3],result[3],araddr,store_addr,store_value,rdata;
    logic [7:0] strb,outstanding;
    logic store_ok,conflict,arvalid,rready,rvalid,rlast,refill,failure;
    x1_cache #(.LD(3),.INDEX(6),.PREFETCH(0)) cache(
        .clk,.rst,.invalidate,.fetch,.fetch_pc,.fetch_next,
        .prepare(load),.early_addr(addr),
        .ihit,.ierror,.instruction,.load,.addr,.data(result),.hit,.joined,
        .refill,.failure,.completed(),.store_ok,.store_addr,.store_value,.strb,
        .arvalid,.rready,.araddr,.arready(1'b1),.rvalid,.rlast,.rresp(2'b0),
        .rid(5'b0),.rdata,.outstanding,.conflict);

    task automatic tick;
        #2; clk=1; #2; clk=0; #2;
    endtask
    // An ordered, eight-beat line. Optionally commit a store on the
    // final beat, after memory has acknowledged the write.
    task automatic fill(input word_t base,input logic race);
        addr[0]=base; load=1; #1;
        assert(!hit[0] && joined[0]);
        tick();
        load=0; #1;
        assert(arvalid && araddr==base && outstanding==1);
        tick();
        for(int i=0;i<8;i++) begin
            rvalid=1; rlast=i==7; rdata=base+64'(i);
            store_ok=rlast && race; #1;
            assert(rready && refill==rlast && !failure);
            tick();
        end
        rvalid=0; rlast=0; store_ok=0;
        assert(outstanding==0);
    endtask
    // Redirect during a fill. The returning row owns the SRAM port,
    // so a redirect to another resident set must wait for a fresh read.
    task automatic code_fill(input word_t base,input word_t redirect_pc);
        fetch=1; fetch_pc=base; fetch_next=base;
        tick();
        assert(arvalid && araddr==base && outstanding==1);
        tick();
        for(int i=0;i<8;i++) begin
            rvalid=1; rlast=i==7; rdata=base+64'(i);
            if(rlast) fetch_next=redirect_pc;
            tick();
        end
        rvalid=0; rlast=0; fetch_pc=redirect_pc; #1;
        assert(!ierror && outstanding==0);
    endtask
    initial begin
        request=0; we=0; load=0; rvalid=0; rlast=0; store_ok=0;
        store_addr=BASE; store_value='hbeef; strb=8'h03; rdata=0;
        for(int i=0;i<16;i++) begin tag[i]=0; dest[i]=0; data[i]=0; end
        for(int i=0;i<3;i++) addr[i]=0;
        tick(); rst=0;
        for(int i=0;i<3;i++) begin
            tag[i]=8'(i*16+1);
            dest[1]=tag[i]; data[1]=64'(i+100); we=2;
            tick();
        end
        we=0; request='h1f; tag[3]=tag[1]; #1;
        assert(grant[4:0]==5'b11011 && value[4]==0);
        assert(value[0]==100 && value[1]==101 && value[3]==101);
        request='h04; #1;
        assert(grant[2] && value[2]==102);
        request='h1f; we=2; data[1]=999; #1;
        assert(forward==4 && grant[2] && value[2]==999);
        tick(); we=0; rst=1; tick(); rst=0; #1;
        assert(value[0]==0 && value[1]==0);

        fill(BASE,0);
        fill(BASE+64,0);
        // Equal words multicast. The same offset in the next set is
        // served by another bank. Its second word aliases the first.
        addr[0]=BASE; addr[1]=BASE+3; addr[2]=BASE+64; load=7; tick();
        assert(hit==7 && !conflict && result[0]==BASE && result[1]==BASE && result[2]==BASE+64);
        addr[2]=BASE+72; #1;
        assert(hit==3 && conflict && !joined[2]);
        load=4; tick();
        assert(hit==4 && !conflict && result[2]==BASE+65);
        load=0; store_ok=1; tick(); store_ok=0; load=1; #1;
        assert(!hit[0] && !joined[0] && conflict);
        tick();
        assert(hit[0] && result[0]==BASE+'hbeef);
        // Same way, different sets. The refill wins the one write port,
        // so the old copy of the write-through line must be invalid.
        fill(BASE+128,1);
        addr[0]=BASE; addr[1]=BASE+128; load=2; tick(); load=3; #1;
        assert(hit==2 && joined[0] && result[1]==BASE+128);
        // A fill racing a committed store to that very line is dropped.
        load=0; store_addr=BASE+192;
        fill(BASE+192,1);
        load=1; #1;
        assert(!hit[0] && joined[0]);
        load=0; rst=1; tick(); rst=0;
        code_fill(BASE,BASE);
        assert(ihit && instruction[63:0]==BASE && instruction[511:448]==BASE+7);
        code_fill(BASE+64,BASE);
        assert(!ihit);
        tick();
        assert(ihit && instruction[63:0]==BASE && !arvalid && outstanding==0);
        invalidate=1; tick();
        assert(!ihit && outstanding==0);
        $display("X1 PRF and synchronous I/D cache banks PASS");
        $finish;
    end
endmodule
