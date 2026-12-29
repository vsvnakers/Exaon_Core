// Exercise the standalone gather client on the SoC's external GPU port.
// CPU fetches NOPs and NPU reads a separate stream throughout the run.
module exn_warp_soc_tb import exn_bus_pkg::*; ();
    bit clk, rst_n, valid, accept;
    logic ready, done;
    logic [31:0] active, fault, stalls;
    logic [31:0][31:0] address, result;
    logic [5:0] lines, unique_words;
    req_t gpu, npu, mem;
    rsp_t gpu_rsp, npu_rsp, mem_rsp;
    stats_t stats[4];
    exn_warp_load client(.*);
    exn_soc #(.L2_BITS(0), .SLC_BITS(8), .PREFETCH(0)) soc(
        .clk, .rst_n, .gpu, .gpu_rsp, .npu, .npu_rsp, .mem, .mem_rsp, .stats,
        .keys('0), .mode('0), .pixel_valid(), .pixel_ready(1'b1), .pixels(),
        .sof(), .eol(), .eof(), .uart_rx_valid(1'b0), .uart_rx_data('0),
        .uart_rx_ready(), .uart_tx_valid(), .uart_tx_data(), .dma_done(),
        .l2_hits(), .slc_hits(), .prefetched()
    );

    bit sending, npu_last;
    addr_t request;
    int cycle, retired, npu_reads, npu_beat, beat;
    function automatic logic [31:0] data(input logic [31:0] addr);
        return addr[23:20] == 0 ? 32'h00000013 : addr ^ 32'h95c317ab;
    endfunction
    function automatic logic [31:0] lane_addr(input int warp, lane);
        return 32'h80100000+512*warp+lane*(warp%2==0 ? 4 : 16);
    endfunction
    task automatic tick;
        mem_rsp='0;
        mem_rsp.arready=!sending && cycle%3!=1;
        mem_rsp.rvalid=sending && cycle%5!=2;
        mem_rsp.rdata=data(request.addr+4*beat);
        mem_rsp.rid=request.id;
        mem_rsp.rlast=beat==int'(request.len);
        #1;
        if (mem.arvalid && mem_rsp.arready) begin
            sending=1; request=mem.ar; beat=0;
        end
        if (mem_rsp.rvalid && mem.rready) begin
            if (mem_rsp.rlast) sending=0;
            beat++;
        end
        if (rst_n && soc.core.retire_valid) retired++;
        if (rst_n && (soc.core.retire_trap || soc.core.bus_fault || mem.awvalid))
            $fatal(1,"unexpected CPU event");
        npu_last=npu_rsp.rvalid && npu.rready && npu_rsp.rlast;
        if (npu_rsp.rvalid && npu.rready) begin
            if (npu_rsp.rdata!==data(npu.ar.addr+4*npu_beat) || npu_rsp.rid!=3 ||
                npu_rsp.rresp!=0 || npu_rsp.rlast!=(npu_beat==3))
                $fatal(1,"NPU response corrupted");
            npu_beat=(npu_beat+1)%4;
        end
        #1; clk=1; #1; clk=0; #1;
        if (npu_last) begin
            npu_reads++;
            npu.ar.addr+=16;
        end
        if (++cycle>50000) $fatal(1,"timeout");
    endtask
    initial begin
        npu='0; tick(); rst_n=1;
        npu.arvalid=1; npu.rready=1;
        npu.ar.addr='h80200000; npu.ar.id=3; npu.ar.len=3; npu.ar.size=2;
        for (int w=0;w<32;w++) begin
            if (!ready) $fatal(1,"unexpected busy");
            active='1;
            for (int i=0;i<32;i++)
                address[i]=lane_addr(w,i);
            valid=1; tick(); valid=0; active='0; address='0;
            while (!done) tick();
            if (fault!=0 || unique_words!=32 || int'(lines)!=(w%2==0 ? 8 : 32))
                $fatal(1,"warp %d fault=%x lines=%d words=%d",w,fault,lines,unique_words);
            for (int i=0;i<32;i++)
                if (result[i]!==data(lane_addr(w,i))) $fatal(1,"warp %d lane %d",w,i);
            accept=1; tick(); accept=0;
        end
        if (retired==0 || npu_reads==0 || stats[2].reads!=640)
            $fatal(1,"missing traffic");
        $display("PASS SoC 32 gathers cycles=%0d cpu_retired=%0d npu_reads=%0d gpu_reads=%0d",
                 cycle,retired,npu_reads,stats[2].reads);
        $finish;
    end
endmodule
