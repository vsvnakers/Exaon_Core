// Run real RV32 code through the FPGA top. DDR here models the AXI side only.
module exn_fpga_tb;
    reg clk=0, rst_n=0, boot_ready=0;
    always #5 clk=!clk;
    wire running, tx, rx_error, fault;
    reg rx_pin=1;
    wire hello = $test$plusargs("HELLO");
    wire rx = hello ? rx_pin : tx;
    reg [31:0] mem[0:511];
    reg [8:0] word_index;
    reg [2:0] left=0, writes=0;
    reg [15:0] cycles=0;
    reg ddr_b=0, ddr_aw=0, got_aw=0, got_w=0, lite_b=0, lite_r=0;
    reg [31:0] value=0;
    reg [1:0] errors=0;
    wire [31:0] araddr, awaddr, wdata, pa, pw, ia, iw, pr, ir;
    wire [7:0] arlen, awlen;
    wire [3:0] ps, is, ds;
    wire arv, rr, awv, wv, wl, br;
    wire paw, pwr, pb, par, pre, iaw, iwr, ib, iar, ire;
    wire arready = !left && cycles[0];
    wire wready = ddr_aw && cycles[0];
    // PCIe accepts W before AW, peripheral bus accepts AW before W.
    exn_fpga_top #(.L1_BITS(4), .CLK_HZ(1000000), .BAUD(100000),
                   .DDR_BASE(32'h20000000)) dut(
        .clk, .rst_n, .boot_ready, .cpu_reset_n(running),
        .uart_tx(tx), .uart_rx(rx), .uart_rx_error(rx_error), .bus_fault(fault),
        .m_ddr_arvalid(arv), .m_ddr_arready(arready), .m_ddr_araddr(araddr), .m_ddr_arlen(arlen),
        .m_ddr_rready(rr), .m_ddr_rvalid(left!=0), .m_ddr_rid(4'b0),
        .m_ddr_rresp(2'b0), .m_ddr_rdata(mem[word_index]), .m_ddr_rlast(left==1),
        .m_ddr_awvalid(awv), .m_ddr_awready(!ddr_aw), .m_ddr_awaddr(awaddr), .m_ddr_awlen(awlen),
        .m_ddr_wvalid(wv), .m_ddr_wready(wready), .m_ddr_wdata(wdata), .m_ddr_wstrb(ds),
        .m_ddr_wlast(wl), .m_ddr_bvalid(ddr_b), .m_ddr_bready(br), .m_ddr_bid(4'b0), .m_ddr_bresp(2'b0),
        .m_pcie_awvalid(paw), .m_pcie_awready(got_w), .m_pcie_awaddr(pa),
        .m_pcie_wvalid(pwr), .m_pcie_wready(!got_w), .m_pcie_wdata(pw), .m_pcie_wstrb(ps),
        .m_pcie_bvalid(lite_b), .m_pcie_bready(pb), .m_pcie_bresp(2'b0),
        .m_pcie_arvalid(par), .m_pcie_arready(!lite_r), .m_pcie_araddr(pr),
        .m_pcie_rvalid(lite_r), .m_pcie_rready(pre), .m_pcie_rresp(2'b0), .m_pcie_rdata(value),
        .m_io_awvalid(iaw), .m_io_awready(!got_aw), .m_io_awaddr(ia),
        .m_io_wvalid(iwr), .m_io_wready(got_aw), .m_io_wdata(iw), .m_io_wstrb(is),
        .m_io_bvalid(lite_b), .m_io_bready(ib), .m_io_bresp(2'b0),
        .m_io_arvalid(iar), .m_io_arready(!lite_r), .m_io_araddr(ir),
        .m_io_rvalid(lite_r), .m_io_rready(ire), .m_io_rresp(2'b0), .m_io_rdata(value)
    );
    // Sample the wire independently of the RTL receiver.
    task check_byte(input [7:0] expected);
        integer i;
        begin
            @(negedge tx);
            repeat(5) @(negedge clk);
            if (tx!==0) $fatal(1,"UART start");
            for (i=0; i<8; i=i+1) begin
                repeat(10) @(negedge clk);
                if (tx!==expected[i]) $fatal(1,"UART data");
            end
            repeat(10) @(negedge clk);
            if (tx!==1) $fatal(1,"UART stop");
        end
    endtask
    initial if ($test$plusargs("HELLO")) begin : check_hello
        integer n;
        reg [9:0] frame;
        wait(running);
        check_byte("E"); check_byte("X"); check_byte("A");
        check_byte("O"); check_byte("N"); check_byte(13); check_byte(10);
        frame={1'b1,8'h71,1'b0};
        fork
            for (n=0; n<10; n=n+1) begin
                rx_pin=frame[n];
                repeat(10) @(negedge clk);
            end
            check_byte("q");
        join
        if (rx_error || fault) $fatal(1,"UART or bus error");
        $display("PASS FPGA hello image and serial echo");
        $finish;
    end
    string image;
    integer words;
    initial begin
        if (!$value$plusargs("HEX=%s",image) || !$value$plusargs("WORDS=%d",words))
            $fatal(1,"Missing program");
        $readmemh(image,mem,0,words-1);
        repeat(5) @(negedge clk);
        rst_n=1;
        repeat(10) @(negedge clk);
        boot_ready=1;
    end
    always @(posedge clk) begin
        cycles <= cycles+1;
        if (cycles>5000) $fatal(1,"FPGA timeout pc=%h",dut.debug_pc);
        if (!boot_ready && (running || arv || awv || paw || iaw)) $fatal(1,"early boot");
        if (arv && arready) begin
            if (araddr[31:11]!=21'h40000 || araddr[3:0]!=0 || arlen!=3 ||
                dut.m_ddr_arburst!=1 || dut.m_ddr_arsize!=2) $fatal(1,"DDR AR");
            word_index<=araddr[10:2]; left<=4;
        end
        if (left!=0 && rr) begin
            left<=left-1'b1; word_index<=word_index+1'b1;
        end
        if (awv && !ddr_aw) begin
            if (awaddr!==32'h20000400 || awlen!=3 || dut.m_ddr_awburst!=1) $fatal(1,"DDR AW");
            ddr_aw<=1;
        end
        if (wv && wready) begin
            if (wl!=(writes==3) || ds!=15 || (writes==0 && wdata!==32'h12345678))
                $fatal(1,"DDR W");
            writes<=writes+1'b1;
            if (wl) begin ddr_aw<=0; ddr_b<=1; end
        end
        if (br && ddr_b) ddr_b<=0;
        if ((iaw && paw) || (iwr && pwr) || (iar && par)) $fatal(1,"overlap");
        if (pwr && !got_w) begin
            if (ps!=15 || pw!==32'h12345678) $fatal(1,"PCIe data");
            got_w<=1; value<=pw;
        end
        if (paw && got_w) begin
            if (pa!=16) $fatal(1,"PCIe address");
            got_w<=0; lite_b<=1;
        end
        if (iaw && !got_aw) begin
            if (ia!=4) $fatal(1,"IO address");
            got_aw<=1;
        end
        if (iwr && got_aw) begin
            if (is!=8 || iw[31:24]!==8'h5a) $fatal(1,"IO data");
            got_aw<=0; value<=iw; lite_b<=1;
        end
        if ((ib || pb) && lite_b) lite_b<=0;
        if (par || iar) begin
            if ((par && pr!=16) || (iar && ir!=4)) $fatal(1,"Lite AR");
            lite_r<=1;
        end
        if ((pre || ire) && lite_r) lite_r<=0;
        if (dut.rvalid && dut.rready && dut.rresp==3) errors[0]<=1;
        if (dut.bvalid && dut.bready && dut.bresp==3) errors[1]<=1;
        if (dut.cpu.retire_ebreak) begin
            if (dut.cpu.debug_a0!==1 || rx_error || writes!=4 || !fault || errors!=3)
                $fatal(1,"FPGA a0=%h rx=%b writes=%d fault=%b errors=%b",
                       dut.cpu.debug_a0,rx_error,writes,fault,errors);
            $display("PASS FPGA DDR bursts, PCIe/IO split AW/W, UART loopback, DECERR and reset");
            $finish;
        end
    end
endmodule
