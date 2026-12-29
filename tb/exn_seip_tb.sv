// RustSBI modifies STIP while a supervisor UART interrupt can be asserted.
module exn_seip_tb;
    bit clk,ext;
    bit rst=1;
    logic [31:0] rd,wd;
    logic [1:0] op;
    exn_csr dut(.clk,.rst,.csr_addr(12'h344),.csr_wdata(wd),.csr_op(op),.csr_we(1'b1),
        .ext_irq_s(ext),.csr_rdata(rd),.is_mret(1'b0),.is_sret(1'b0),.retire_count(2'd0),
        .sw_irq(1'b0),.timer_irq(1'b0),.ext_irq_m(1'b0),.mtime_in(64'd0),.take_irq(1'b0),
        .take_exception(1'b0),.exception_cause(0),.exception_tval(0),.epc(0),
        .csr_valid(),.priv_out(),.mepc_out(),.sepc_out(),.trap_target_out(),.trap_cause_out(),
        .irq_pending(),.satp_out(),.mstatus_mprv(),.mstatus_mpp(),.mstatus_sum(),
        .mstatus_mxr(),.mstatus_tvm(),.mstatus_tw(),.mstatus_tsr());
    task automatic write(input logic [1:0] command,input int value,input int expected);
        wd=value; op=command; #1; clk=1; #1; clk=0; #1;
        if (rd!==expected) $fatal(1,"mip %x expected %x",rd,expected);
    endtask
    initial begin
        write(0,0,0); rst=0;
        ext=1; write(2,32'h20,32'h220);
        ext=0; write(0,0,32'h20);
        ext=1; write(3,32'h20,32'h200);
        ext=0; write(0,0,0);
        write(1,32'h200,32'h200);
        write(2,32'h20,32'h220);
        ext=1; write(3,32'h200,32'h220);
        ext=0; write(0,0,32'h20);
        $display("PASS mip.SEIP software and external interrupt independence");
        $finish;
    end
endmodule
