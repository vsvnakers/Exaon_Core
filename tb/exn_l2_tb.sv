// Small direct-mapped instance to force conflicts and interleave writes.
module exn_l2_tb;
    reg clk=0, rst=1, invalidate=0;
    always #5 clk=~clk;
    task tick;
        begin @(posedge clk); #1; end
    endtask
    localparam [31:0] A=32'h80000000;
    reg [31:0] addr=A, data=0, waddr=A;
    reg [7:0] len=3;
    reg ireq=0, dreq=0, wr=0, rv=0, last=0, arready=0;
    reg [1:0] err=0;
    wire ir, dr, iv, dv, il, dl, ar, rr, wr_ready;
    wire [31:0] idata, ddata;
    wire [1:0] ie, de;
    exn_axi_arbiter #(.L2_INDEX_BITS(3)) dut (
        .clk(clk), .rst(rst), .invalidate_l2(invalidate), .ifu_req_valid(ireq), .ifu_req_ready(ir),
        .ifu_addr(addr), .ifu_len(len), .ifu_resp_valid(iv), .ifu_resp_last(il),
        .ifu_rdata(idata), .ifu_resp(ie), .lsu_rd_req_valid(dreq), .lsu_rd_req_ready(dr),
        .lsu_rd_addr(addr), .lsu_rd_len(len), .lsu_rd_size(3'd2),
        .lsu_rd_resp_valid(dv), .lsu_rd_resp_last(dl), .lsu_rd_rdata(ddata), .lsu_rd_resp(de),
        .arvalid(ar), .arready(arready), .rvalid(rv), .rready(rr),
        .rlast(last), .rdata(data), .rresp(err),
        .lsu_wr_req_valid(wr), .lsu_wr_req_ready(wr_ready), .lsu_wr_addr(waddr),
        .lsu_wr_size(3'd2), .lsu_wr_len(8'd0), .lsu_wr_wvalid(1'b1),
        .lsu_wr_wlast(1'b1), .lsu_wr_wstrb(4'hf), .lsu_wr_wdata(32'd1),
        .awready(1'b1), .wready(1'b1), .bvalid(1'b1), .bresp(2'b00)
    );
    task access_line(input bit lsu, hit, input integer words, seed, bad, collision);
        integer k;
        begin
            len=words-1; dreq=lsu; ireq=!lsu; #1;
            if ((lsu ? dr : ir) !== 1) $fatal(1,"request blocked");
            tick(); dreq=0; ireq=0;
            tick();
            if (ar !== !hit) $fatal(1,"unexpected external request %h hit=%b",addr,hit);
            if (!hit) begin
                tick();
                if (!ar) $fatal(1,"address not held");
                arready=1;
            end
            tick(); arready=0;
            for (k=0; k<words; k=k+1) begin
                if (!hit) begin
                    if (iv || dv) $fatal(1,"spurious beat");
                    tick();
                end
                data=hit ? 32'hdeadbeef : seed+k;
                rv=!hit; last=(k==words-1); err=k==bad ? 2 : 0;
                wr=(k==collision); #1;
                if (ar || rr !== !hit || iv !== !lsu || dv !== lsu ||
                    (lsu ? ddata : idata) !== seed+k || (lsu ? dl : il) !== last ||
                    (lsu ? de : ie) !== err) $fatal(1,"beat %d",k);
                tick(); rv=0; wr=0; last=0; err=0; #1;
            end
            repeat (3) tick();
            if (iv || dv) $fatal(1,"duplicate response");
        end
    endtask
    integer j;
    initial begin
        tick(); rst=0;
        access_line(0,0,4,100,-1,-1);
        access_line(1,1,4,100,-1,-1);
        addr=A+128;
        for (j=0;j<4;j=j+1) access_line(1,0,4,200,j,-1);
        addr=A;
        access_line(0,1,4,100,-1,-1);
        wr=1; tick(); wr=0;
        if (ir || dr || wr_ready) $fatal(1,"same-line write hazard");
        repeat (3) tick();
        for (j=0;j<4;j=j+1) access_line(0,0,4,300,-1,j);
        access_line(1,0,4,400,-1,-1);
        access_line(0,1,4,400,-1,-1);
        access_line(0,0,1,500,-1,-1);
        addr=32'h40000000;
        repeat (2) access_line(1,0,4,600,-1,-1);
        addr=A+128;
        access_line(0,0,4,700,-1,-1);
        addr=A;
        access_line(1,0,4,800,-1,-1);
        rst=1; tick(); rst=0;
        access_line(1,0,4,900,-1,-1);
        // Walk two rows in each of the four banks, with different data.
        for (j=1;j<8;j=j+1) begin
            addr=A+16*j;
            access_line(0,0,4,900+4*j,-1,-1);
        end
        for (j=7;j>=0;j=j-1) begin
            addr=A+16*j;
            access_line(1,1,4,900+4*j,-1,-1);
        end
        invalidate=1; tick(); invalidate=0;
        addr=A;
        access_line(1,0,4,901,-1,-1);
        $display("PASS L2 sharing, conflicts, error beats, invalidation, bypass and reset");
        $finish;
    end
endmodule
