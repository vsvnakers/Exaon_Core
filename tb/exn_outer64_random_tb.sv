// Independent request and response backpressure on both clients and AXI.
// The memory model accepts four addresses and returns complete lines in order.
module exn_outer64_random_tb;
    localparam integer N=4096;
    reg clk=0,rst=1,block_new=0,invalidate=0;
    reg [11:6] invalidate_line;
    reg cpu_valid=0,cpu_take=0,dev_valid=0,dev_take=0;
    reg [63:6] cpu_line,dev_line;
    reg [2:0] cpu_prot=5;
    reg arready=0,rvalid=0,rlast=0,rerror=0;
    reg [63:0] rdata;
    wire cpu_ready,cpu_rsp,dev_ready,dev_rsp,dev_error,idle;
    wire [511:0] cpu_data,dev_data;
    wire [7:0] cpu_errors;
    wire arvalid,rready;
    wire [63:6] arline;
    wire [2:0] arprot;
    exn_outer64 #(.L2_BITS(4),.L3_BITS(6)) dut(.*);

    reg [63:6] memory[0:3],expected[0:3],cpu_expected,stalled_line;
    reg [2:0] stalled_prot;
    reg stalled=0;
    integer i,j,issued=0,done=0,beat=0,cc=0,cr=0,dc=0,dr=0,peak=0;
    reg [31:0] rng=32'h6510f624;
    reg got_cpu,got_dev,took_cpu,took_dev,sent,received;
    function automatic [63:6] pick(input [7:0] bits);
        // Mix compulsory, conflict and shared-line reads, including above 4 GiB.
        pick=bits[7:6]==3 ? 58'h2000021 : (bits[6] ? 58'h6000000 : 58'h2000000)+bits[5:0];
    endfunction
    function automatic [63:0] word(input [63:6] a,input [2:0] b);
        word={a,b,3'b0} ^ 64'h0807060504030201;
    endfunction
    task tick;
        #1 clk=1; #1 clk=0; #1;
    endtask
    initial begin
        tick; rst=0;
        for(i=0;i<300000 && (cr<N || dr<N || !idle);i=i+1) begin
            rng=rng*1664525+1013904223;
            if(!cpu_valid && cc<N && rng[8]) begin cpu_valid=1; cpu_line=pick(rng[7:0]); end
            if(!dev_valid && dc<N && rng[17]) begin dev_valid=1; dev_line=pick(rng[16:9]); end
            cpu_take=rng[18]; dev_take=rng[19];
            arready=rng[20] && issued-done<4;
            if(!rvalid && issued!=done && rng[21]) begin
                rvalid=1; rlast=beat==7;
                rdata=word(memory[done%4],beat[2:0]);
                // A single bad beat must prevent publication on every retry.
                rerror=memory[done%4][11:6]==7 && beat==3;
            end
            if(i%499==0) block_new=1;
            #1;
            invalidate=block_new && idle;
            invalidate_line=rng[27:22];
            #1;
            if(stalled && (!arvalid || arline!==stalled_line || arprot!==stalled_prot))
                $fatal(1,"AR changed during backpressure");
            stalled=arvalid && !arready;
            stalled_line=arline; stalled_prot=arprot;
            if(cpu_rsp) begin
                if(cr>=cc || cpu_errors!==(cpu_expected[11:6]==7 ? 8'h08 : 8'h00))
                    $fatal(1,"CPU response %d",cr);
                for(j=0;j<8;j=j+1)
                    if(cpu_data[64*j+:64]!==word(cpu_expected,j[2:0])) $fatal(1,"CPU data %d",cr);
            end
            if(dev_rsp) begin
                if(dr>=dc || dev_error!==(expected[dr%4][11:6]==7)) $fatal(1,"device response %d",dr);
                for(j=0;j<8;j=j+1)
                    if(dev_data[64*j+:64]!==word(expected[dr%4],j[2:0])) $fatal(1,"device data %d",dr);
            end
            got_cpu=cpu_valid && cpu_ready; got_dev=dev_valid && dev_ready;
            took_cpu=cpu_rsp && cpu_take; took_dev=dev_rsp && dev_take;
            sent=arready && arvalid; received=rvalid && rready;
            tick;
            if(invalidate) begin invalidate=0; block_new=0; end
            if(took_cpu) cr=cr+1;
            if(took_dev) dr=dr+1;
            if(got_cpu) begin cpu_expected=cpu_line; cc=cc+1; cpu_valid=0; end
            if(got_dev) begin expected[dc%4]=dev_line; dc=dc+1; dev_valid=0; end
            if(sent) begin memory[issued%4]=stalled_line; issued=issued+1; end
            if(received) begin
                if(beat==7) done=done+1;
                beat=(beat+1)%8; rvalid=0;
            end
            if(issued-done>peak) peak=issued-done;
        end
        if(cr!=N || dr!=N || issued!=done || !idle || peak!=4) $fatal(1,"coverage or deadlock");
        $display("PASS L2/L3 CPU=%0d device=%0d reads=%0d peak=%0d",cr,dr,issued,peak);
        $finish;
    end
endmodule
