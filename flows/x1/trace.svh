// P4 benchmark-only execution trace. No faults or interrupts are allowed.
// Link instruction metadata at EX with actual GPR values at retirement.
typedef struct packed {logic [63:0] pc; logic [31:0] ins; logic [63:0] addr;} meta_t;
meta_t fifo[32];
integer head=0, tail=0, fd;
string filename;
initial if ($value$plusargs("record=%s",filename)) fd=$fopen(filename,"wb");
task automatic emit(input [69:0] destination);
    meta_t u;
    logic [63:0] value;
    begin
        u=fifo[head%32];
        value=destination[69] && destination[68:64]!=0 ? destination[63:0] : 0;
        $fwrite(fd,"%u%u%u%u",u.pc,u.ins,u.addr,value);
        head++;
    end
endtask
always @(posedge clk) if(rst_n && fd!=0) begin
    if(dut.cpu.retire) begin
        emit(dut.cpu.commit[139:70]);
        if(dut.cpu.dual) emit(dut.cpu.commit[69:0]);
    end
    if(dut.cpu.issue) begin
        if(dut.cpu.trap) $fatal(1,"P4 exception in trace");
        fifo[tail%32]={dut.cpu.xpc,dut.cpu.inst,(dut.cpu.load || dut.cpu.store || dut.cpu.amo) ? dut.cpu.addr : 64'b0};
        tail++;
        if(dut.cpu.two && dut.cpu.legal2) begin
            fifo[tail%32]={dut.cpu.pc1,dut.cpu.second,64'b0};
            tail++;
        end
    end
    if(tail-head>32) $fatal(1,"trace queue overflow");
end
final if(fd!=0) $fclose(fd);
