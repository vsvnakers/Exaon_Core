// Two passes through a 384 KiB contiguous, read-only working set. Feed a
// fill only on a real miss. Time here measures no DRAM or CPU latency.
module exn_l3_capacity_tb;
    logic clk=0, rst=1, inspect=0, install=0, invalidate_all=0;
    logic [27:0] addr;
    logic [1:0] hit;
    logic [127:0] data[2];
    logic [1:0] miss;
    int hits[2];
    localparam int LINES=24576;
    for (genvar i=0;i<2;i++) begin : variants
        exn_line_store #(.INDEX(14),.TWO_WAY(i==1)) dut(
            .clk,.rst,.inspect,.lookup(addr),.fill(addr),.evict('0),
            .install(install && miss[i]),.invalidate(1'b0),.invalidate_all,
            .payload({16'hcafe,{4{addr}}}),.hit(hit[i]),.data(data[i]));
    end
    task automatic tick;
        #1; clk=1; #1; clk=0; #1;
    endtask
    initial begin
        tick(); rst=0;
        for (int pass=0;pass<2;pass++) begin
            hits[0]=0; hits[1]=0;
            for (int j=0;j<LINES;j++) begin
                addr=28'h8000000+j[27:0];
                inspect=1; tick(); inspect=0;
                for (int i=0;i<2;i++) if (hit[i]) begin
                    if (data[i]!={16'hcafe,{4{addr}}}) $fatal(1,"alias %x",addr);
                    hits[i]++;
                end
                miss=~hit;
                install=1; tick(); install=0;
            end
            if (pass==0 && (hits[0]!=0 || hits[1]!=0)) $fatal(1,"cold hit");
        end
        if (hits[0]!=8192 || hits[1]!=LINES) $fatal(1,"capacity %d %d",hits[0],hits[1]);
        invalidate_all=1; tick(); invalidate_all=0;
        inspect=1; tick();
        if (|hit) $fatal(1,"stale after invalidation");
        $display("PASS 384 KiB second pass: direct 256 KiB %0d/%0d, two-way 512 KiB %0d/%0d",
                 hits[0],LINES,hits[1],LINES);
        $finish;
    end
endmodule
