// Exercise the same high address bits on RTL and a Yosys-generated netlist.
module exn_pmp64_tb;
    reg clk=0,rst=1,write=0,machine=0,execute=0,store=0;
    reg [11:0] csr;
    reg [63:0] data;
    reg [63:12] page;
    wire known,allow,locked;
    wire [63:0] value;
    exn_pmp64 dut(.*);
    localparam [63:0] BASE=64'h00ab_1234_5678_0000;
    task tick;
        begin #1 clk=1; #1 clk=0; #1; end
    endtask
    task put;
        input [11:0] num;
        input [63:0] val;
        begin csr=num; data=val; write=1; tick; write=0; end
    endtask
    task check;
        input [11:0] num;
        input [63:0] expected;
        begin
            csr=num; #1;
            if(!known || value!==expected) $fatal(1,"PMP CSR %x got %h expected %h",num,value,expected);
        end
    endtask
    task access;
        input [63:0] address;
        input [2:0] expected;
        begin
            page=address[63:12];
            store=0; execute=0; #1;
            if(allow!==expected[0]) $fatal(1,"PMP read %h",address);
            store=1; #1;
            if(allow!==expected[1]) $fatal(1,"PMP write %h",address);
            store=0; execute=1; #1;
            if(allow!==expected[2]) $fatal(1,"PMP fetch %h",address);
        end
    endtask
    initial begin
        tick; rst=0;
        access(BASE,0);
        put(12'h3b0,(BASE>>2)|511);
        put(12'h3b1,(BASE+4096)>>2);
        put(12'h3bf,~64'b0);
        put(12'h3a2,64'h1f00000000000000);
        // Locked read-only TOR outranks a catch-all NAPOT.
        put(12'h3a0,64'h8900);
        if(!locked) $fatal(1,"PMP lock lost");
        put(12'h3b0,0);
        put(12'h3b1,0);
        put(12'h3a0,0);
        check(12'h3b0,BASE>>2);
        check(12'h3b1,(BASE+4096)>>2);
        check(12'h3a0,64'h8900);
        access(BASE-4096,7);
        access(BASE,1);
        access(BASE+4096,7);
        machine=1;
        access(BASE,1);
        rst=1; tick; rst=0; machine=0;
        if(locked) $fatal(1,"PMP reset");
        // 8 KiB NAPOT. G-1 must survive switching to OFF and back.
        put(12'h3b0,(BASE>>2)|1023);
        put(12'h3a0,64'h1d);
        check(12'h3b0,(BASE>>2)|1023);
        access(BASE,5); access(BASE+4096,5); access(BASE+8192,0);
        put(12'h3a0,0);
        check(12'h3b0,BASE>>2);
        put(12'h3a0,64'h1d);
        check(12'h3b0,(BASE>>2)|1023);
        machine=1;
        access(BASE,7);
        $display("PASS PMP high bits, granularity, locks, priority and bounds");
        $finish;
    end
endmodule
