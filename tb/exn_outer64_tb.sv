// Exercise the real line controller with small arrays to force conflicts.
module exn_outer64_tb;
    logic clk=0,rst=1,block_new=0,idle,invalidate=0;
    logic [9:6] invalidate_line;
    logic cpu_valid=0,cpu_ready,cpu_rsp,cpu_take=0;
    logic dev_valid=0,dev_ready,dev_rsp,dev_take=0,dev_error;
    logic [63:6] cpu_line,dev_line,arline;
    logic [2:0] cpu_prot=5,arprot;
    logic [511:0] cpu_data,dev_data;
    logic [7:0] cpu_errors;
    logic arvalid,arready=1,rvalid=0,rlast=0,rerror=0,rready;
    logic [63:0] rdata;
    exn_outer64 #(.L2_BITS(2),.L3_BITS(4)) dut(.*);
    localparam logic [63:6] A=58'h2000000;
    integer requests=0,returned=0,n=0;
    logic [63:6] bus[32];
    always @(posedge clk) begin
        n<=n+1;
        if(n>600) $fatal(1,"timeout");
        if(arvalid && arready) begin
            if(arline<A || arprot!=0 && arprot!=5) $fatal(1,"bad read");
            bus[requests]<=arline;
            requests<=requests+1;
        end
    end
    task tick;
        #1 clk=1; #1 clk=0; #1;
    endtask
    task cpu(input logic [63:6] a);
        cpu_valid=1; cpu_line=a; #1;
        while(!cpu_ready) tick;
        tick; cpu_valid=0; tick;
    endtask
    task device(input logic [63:6] a);
        dev_valid=1; dev_line=a; #1;
        while(!dev_ready) tick;
        tick; dev_valid=0; tick;
    endtask
    task fill_line(input logic [63:6] a,input integer bad);
        while(requests==returned) tick;
        if(bus[returned]!==a) $fatal(1,"unexpected AR %h expected %h",bus[returned],a);
        for(integer i=0;i<8;i++) begin
            rvalid=1; rlast=i==7; rerror=i==bad;
            rdata={a,i[2:0],3'b0}; #1;
            while(!rready) tick;
            tick;
            rvalid=0; tick;
        end
        returned=returned+1; rlast=0; rerror=0;
    endtask
    task consume_dev(input logic [63:6] a);
        if(!dev_rsp || dev_error || dev_data[511:448]!=={a,6'd56}) $fatal(1,"device %h",a);
        dev_take=1; tick; dev_take=0;
    endtask
    task consume_cpu(input logic [63:6] a,input logic [7:0] bad);
        if(!cpu_rsp || cpu_errors!==bad || cpu_data[63:0]!=={a,6'd0}) $fatal(1,"CPU %h",a);
        cpu_take=1; tick; cpu_take=0;
    endtask
    initial begin
        tick; rst=0; tick;
        device(58'h400000); // MMIO cannot be read through the cache port.
        if(!dev_rsp || !dev_error || requests!=0) $fatal(1,"device MMIO");
        dev_take=1; tick; dev_take=0;
        // CPU miss, automatic next-line request and a merged device read.
        arready=0;
        cpu(A); tick; tick; device(A);
        if(!arvalid || arline!=A) $fatal(1,"unstable AR");
        arready=1;
        device(A+3); device(A+4); tick; tick;
        if(requests!=4 || dut.valid!=15 || dev_ready) $fatal(1,"MSHR depth req=%0d active=%b",requests,dut.valid);
        fill_line(A,-1);
        consume_cpu(A,0);
        consume_dev(A);
        // A private hit must complete before three pending refills.
        cpu(A);
        consume_cpu(A,0);
        device(A);
        if(dev_rsp) $fatal(1,"device order");
        fill_line(A+1,-1);
        fill_line(A+3,-1);
        consume_dev(A+3);
        fill_line(A+4,-1);
        consume_dev(A+4); consume_dev(A);
        if(requests!=4) $fatal(1,"duplicate miss");

        // A+4 was only fetched by the device. Promote it from shared L3.
        cpu(A+4); block_new=1; consume_cpu(A+4,0);
        tick; block_new=0;
        cpu(A); block_new=1; consume_cpu(A,0);
        tick; block_new=0;
        if(requests!=4 || !idle) $fatal(1,"L3 promotion");
        invalidate=1; invalidate_line=A[9:6]; tick; invalidate=0;
        cpu(A); block_new=1;
        fill_line(A,5); consume_cpu(A,8'h20);
        block_new=0;
        cpu(A); block_new=1;
        fill_line(A,-1); consume_cpu(A,0);
        block_new=0;
        // End of page. A speculative request must not escape this page.
        cpu(A+63); fill_line(A+63,-1); consume_cpu(A+63,0);
        tick; tick;
        if(!idle || requests!=7) $fatal(1,"speculation across page");
        $display("PASS RV64 L2/L3, four in-flight lines, merge, order, hit under miss, retry and invalidate");
        $finish;
    end
endmodule
