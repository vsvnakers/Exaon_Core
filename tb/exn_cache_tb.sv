// Isolate burst timing, errors, response backpressure and invalidation.
module exn_cache_tb;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;
    task tick;
        begin @(posedge clk); #1; end
    endtask

    localparam [31:0] BASE = 32'h80000000;
    reg [31:0] addr, data;
    reg req, ready, beat, last, flush, inv;
    reg [1:0] error;
    wire ir, iv, wide, im;
    wire [31:0] iw, inext;
    wire [1:0] ie;
    exn_icache #(.INDEX_BITS(2), .BURST_ENABLE(1)) ic (
        .clk(clk), .rst(rst), .cpu_req_valid(req), .cpu_req_ready(ir),
        .cpu_addr(addr), .cpu_resp_ready(ready), .cpu_resp_valid(iv),
        .cpu_rdata(iw), .cpu_next_word(inext), .cpu_resp(ie), .cpu_wide(wide),
        .mem_req_valid(im), .mem_req_ready(1'b1), .mem_resp_valid(beat),
        .mem_resp_last(last), .mem_rdata(data), .mem_resp(error),
        .flush(flush), .invalidate(inv), .invalidate_addr(addr)
    );

    reg drq, store, clean, bvalid, fast_load, wb_ready;
    reg [1:0] bresp;
    wire cleaned, wb_valid, wb_last;
    wire [31:0] wb_data;
    wire dr, dv, dm, fast_hit, tail_error;
    wire [31:0] dw;
    wire [1:0] de;
    exn_dcache #(.SET_BITS(2)) dc (
        .clk(clk), .rst(rst), .fast_load(fast_load), .fast_hit(fast_hit), .tail_error(tail_error), .fast_data(), .cpu_req_valid(drq), .cpu_req_ready(dr),
        .cpu_addr(addr), .cpu_write(store), .cpu_size(3'd2),
        .cpu_wdata(32'h12345678), .cpu_wstrb(4'b0010),
        .cpu_resp_valid(dv), .cpu_rdata(dw), .cpu_resp(de), .flush_req(clean),
        .flush_done(cleaned), .invalidate_clean(flush),
        .mem_rd_req_valid(dm), .mem_rd_req_ready(1'b1),
        .mem_rd_resp_valid(beat), .mem_rd_resp_last(last),
        .mem_rd_rdata(data), .mem_rd_resp(error), .mem_wr_req_ready(1'b1),
        .mem_wr_wvalid(wb_valid), .mem_wr_wdata(wb_data), .mem_wr_wlast(wb_last),
        .mem_wr_wready(wb_ready), .mem_wr_bvalid(bvalid), .mem_wr_bresp(bresp)
    );

    task reset;
        begin
            fast_load=1; wb_ready=1;
            clean = 0; bvalid = 0; bresp = 0; req = 0; drq = 0; store = 0; ready = 1; beat = 0; last = 0;
            flush = 0; inv = 0; addr = BASE; data = 0; error = 0;
            rst = 1; tick(); rst = 0;
        end
    endtask

    task ic_fill(input integer off, stall, bad, cancel);
        integer k, first;
        begin
            addr = BASE + 4*off; req = 1; #1;
            if ({ir,im} !== 2'b11) $fatal(1,"expected I miss");
            tick(); req = 0; ready = !stall;
            first = off < 2 && (bad < 0 || bad > off+1) ? off+1 : 3;
            for (k=0; k<4; k=k+1) begin
                beat = 1; last = k==3; data = 100+k; error = k==bad ? 2 : 0;
                flush = cancel==1 && k==2; inv = cancel==2 && k==3;
                #1;
                if (iv !== (k==first || (stall && k>first))) $fatal(1,"I response timing %d %d",off,k);
                if (iv) begin
                    if (ie !== (bad>=0 && bad<=first ? 2'b10 : 2'b00)) $fatal(1,"I status");
                    if (iw !== 100+off || wide !== (off!=3)) $fatal(1,"I word");
                    if (wide && inext !== 101+off) $fatal(1,"I next word");
                end
                tick(); beat = 0; last = 0; inv = 0; flush = 0; error = 0; data = 0;
                // Insert a bubble on the refill bus after each beat.
                #1;
                if (iv !== (stall && k>=first)) $fatal(1,"dropped/duplicate I response");
                if (iv && (iw !== 100+off || (wide && inext !== 101+off))) $fatal(1,"unstable I data");
                tick();
            end
            ready = 1; tick();
            req = 1; #1;
            if (im !== (bad>=0 || cancel!=0)) $fatal(1,"I line installed incorrectly");
            if (!im) begin
                tick(); req = 0; #1;
                if (!iv || iw !== 100+off || wide !== (off!=3) ||
                    (wide && inext !== 101+off)) $fatal(1,"I hit pair");
            end
        end
    endtask

    task dc_fill(input integer off, bad, write);
        integer k;
        begin
            fast_load=0; // conservative PTW/atomic and write path
            addr = BASE + 4*off; drq = 1; store = write; #1;
            if ({dr,dv} !== 2'b10) $fatal(1,"expected D miss");
            tick(); drq = 0;
            if (dm !== 1'b1) $fatal(1,"D refill request");
            tick();
            for (k=0; k<4; k=k+1) begin
                beat = 1; last = k==3; data = 100+k; error = k==bad ? 2 : 0; #1;
                if (dv !== last) $fatal(1,"D response timing");
                if (dv && (de !== (bad>=0 ? 2'b10 : 2'b00) || dw !== 100+off))
                    $fatal(1,"D refill result");
                tick(); beat = 0; last = 0; error = 0; #1;
                if (dv !== 0) $fatal(1,"duplicate D response");
                tick();
            end
            fast_load=1; store = 0; drq = 1; #1;
            if (fast_hit !== (bad<0)) $fatal(1,"D line installed incorrectly");
            tick(); drq=0; #1;
            if (bad<0 && dw !== (100+off+(write ? 32'h5600 : 0))) $fatal(1,"D store merge");
        end
    endtask

    task clean_line(input integer fail);
        integer k, words;
        begin
            drq=0; clean=1; tick(); clean=0; words=0;
            for (k=0; k<32 && !cleaned; k=k+1) begin
                if (wb_valid) begin
                    if (wb_data !== 100+words+(words==0 ? 32'h5600 : 0) ||
                        wb_last !== (words==3)) $fatal(1,"writeback data");
                    wb_ready=0;
                    repeat(3) begin
                        tick();
                        if (!wb_valid || wb_data !== 100+words+(words==0 ? 32'h5600 : 0) ||
                            wb_last !== (words==3)) $fatal(1,"stalled writeback changed");
                    end
                    wb_ready=1;
                    words=words+1;
                end
                tick();
                bvalid=words==4;
                bresp=fail ? 2 : 0;
            end
            bvalid=0;
            if (!cleaned || words!=4) $fatal(1,"incomplete clean");
            flush=1; tick(); flush=0; drq=1; #1;
            if (fast_hit !== (fail!=0)) $fatal(1,"clean invalidation lost dirty data or retained clean line");
        end
    endtask

    // Earlier errors suppress a speculative restart. An error after a
    // successful restart cancels installation and raises the sideband once.
    task load_restart(input integer word_num, bad_beat);
        integer k, first;
        begin
            reset();
            addr=BASE+4*word_num; drq=1; tick(); drq=0; tick();
            first=(bad_beat>=0 && bad_beat<=word_num) ? 3 : word_num;
            for (k=0; k<4; k=k+1) begin
                data=300+k; beat=1; last=k==3; error=k==bad_beat ? 2 : 0; #1;
                if (dv!==(k==first) || tail_error!==(k==bad_beat && k>first))
                    $fatal(1,"D restart timing word=%d bad=%d beat=%d",word_num,bad_beat,k);
                if (dv && (dw!==300+word_num ||
                    de!==((bad_beat>=0 && bad_beat<=word_num) ? 2 : 0)))
                    $fatal(1,"D restart payload");
                tick(); beat=0; last=0; error=0; #1;
                if (dv || tail_error) $fatal(1,"extra response in D bubble");
                tick();
            end
            drq=1; #1;
            if (fast_hit!==(bad_beat<0)) $fatal(1,"D failed fill is resident");
        end
    endtask

    task data_tail(input integer failure);
        begin
            reset(); dc_fill(0,-1,0); // way zero is resident
            addr=BASE+64; drq=1; #1;
            if (!dr || fast_hit) $fatal(1,"expected D miss in second way");
            tick(); drq=0; tick();
            beat=1; data=200; #1;
            if (!dv || dw!==200 || de!=0) $fatal(1,"critical beat restart");
            tick(); beat=0; drq=1; addr=BASE+128; #1;
            if (dr || dv || dm) $fatal(1,"second D miss overwrote MSHR");
            addr=BASE; store=1; #1;
            if (dr) $fatal(1,"store during refill");
            store=0; fast_load=0; #1;
            if (dr) $fatal(1,"PTW during refill");
            fast_load=1; addr=BASE+68; data=201; beat=1; #1;
            if (!dr || !dv || fast_hit || dw!==201 || dm) $fatal(1,"D merge");
            tick(); addr=BASE+12; data=202; #1;
            if (!dr || !fast_hit || dv) $fatal(1,"D hit under miss");
            tick(); drq=0; beat=0; #1;
            if (dw!==103 || dv) $fatal(1,"D other way corrupted");
            beat=1; last=1; error=failure ? 2 : 0; data=203; #1;
            if (dv || tail_error!==(failure!=0)) $fatal(1,"D tail error/duplicate");
            tick(); beat=0; last=0; error=0; drq=1; addr=BASE+72; #1;
            if (fast_hit!==(failure==0) || tail_error) $fatal(1,"D install on failed tail");
            tick(); drq=0; #1;
            if (!failure && dw!==202) $fatal(1,"D refill bank lost data");
        end
    endtask

    task instruction_tail(input integer other, failure);
        begin
            reset(); ic_fill(0,0,-1,0);
            addr=BASE+64; req=1; tick(); req=0;
            beat=1; data=200; tick(); data=201; #1;
            if (!iv || iw!==200 || inext!==201) $fatal(1,"I early pair");
            tick(); req=1; addr=other ? BASE : BASE+72; data=202; #1;
            if (!ir || im || iv) $fatal(1,"I tail request");
            tick(); req=0; ready=0; data=203; last=1; error=failure ? 2 : 0; #1;
            if (!iv || iw!==(other ? 100 : 202) || inext!==(other ? 101 : 203) ||
                ie!==((!other && failure) ? 2 : 0)) $fatal(1,"I tail response");
            tick(); beat=0; last=0; error=0; data=0;
            repeat (2) begin
                if (!iv || iw!==(other ? 100 : 202) || inext!==(other ? 101 : 203) ||
                    ie!==((!other && failure) ? 2 : 0)) $fatal(1,"held I response");
                tick();
            end
            ready=1; tick(); req=1; addr=BASE+64; #1;
            if (iv || im!==(failure!=0)) $fatal(1,"I install or duplicate");
        end
    endtask

    integer off, bad, stall;
    initial begin
        for (bad=0; bad<2; bad=bad+1) begin
            data_tail(bad);
            instruction_tail(0,bad);
            instruction_tail(1,bad);
        end
        $display("PASS L1 critical beat, hit under miss, merged tail, stalls and error isolation");
        for (off=0; off<4; off=off+1) begin
            for (bad=-1; bad<4; bad=bad+1) begin
                load_restart(off,bad);
                for (stall=0; stall<2; stall=stall+1) begin
                    reset(); ic_fill(off,stall,bad,0);
                    reset(); dc_fill(off,bad,stall);
                end
            end
            reset(); ic_fill(off,0,-1,1);
            reset(); ic_fill(off,0,-1,2);
        end
        reset(); dc_fill(0,-1,1);
        // One hit each clock, followed by a blocking PTW/AMO-style read.
        drq=1;
        for (off=0;off<4;off=off+1) begin
            addr=BASE+4*off; #1;
            if (!dr || !fast_hit || dv) $fatal(1,"pipelined read handshake");
            tick();
            if (dw !== 100+off+(off==0 ? 32'h5600 : 0)) $fatal(1,"hit beat");
        end
        fast_load=0; addr=BASE+8; #1;
        if (dv || fast_hit || !dr) $fatal(1,"blocking read accepted early");
        tick(); drq=0; #1;
        if (!dv || dr || dw!==102) $fatal(1,"blocking read response");
        tick(); fast_load=1;
        clean_line(1); // failed response must preserve the dirty line
        clean_line(0); // retry writes the same data, then invalidates
        $display("PASS failed clean, retry and invalidation");
        // Two tags in the same set, alternating ways and word parity.
        reset(); ic_fill(0,0,-1,0);
        addr=BASE+64; req=1; tick(); req=0;
        for (off=0;off<4;off=off+1) begin
            beat=1; last=off==3; data=200+off; tick();
        end
        beat=0; last=0;
        for (off=0;off<4;off=off+1) begin
            for (stall=0;stall<2;stall=stall+1) begin
                req=1; ready=1; addr=BASE+64*stall+4*off; #1;
                if (!ir || im) $fatal(1,"unexpected bank miss");
                tick(); ready=0; addr=BASE+64*(1-stall); #1;
                repeat (2) begin
                    if (ir || !iv || iw !== 100+100*stall+off || wide !== (off!=3) ||
                        (wide && inext !== 101+100*stall+off)) $fatal(1,"bank select or hold");
                    tick();
                end
            end
        end
        // Last hit was way 1. Accept a way-0 hit, then a same-set miss
        // while retiring it. The delayed LRU update must evict way 1.
        addr=BASE; ready=1; req=1; tick();
        addr=BASE+128; ready=0; repeat (2) tick();
        ready=1; #1;
        if (!iv || !im || !ir || iw !== 100) $fatal(1,"hit to conflict miss");
        tick(); req=0;
        for (off=0;off<4;off=off+1) begin
            beat=1; last=off==3; data=300+off; tick();
        end
        beat=0; last=0; req=1; addr=BASE; #1;
        if (!ir || im) $fatal(1,"delayed LRU evicted most recent hit");
        tick(); addr=BASE+64; #1;
        if (!im || !iv || iw !== 100) $fatal(1,"wrong conflict victim");
        $display("PASS delayed LRU forwarding across a stalled hit");
        $display("PASS both ways, all offsets and stalled bank outputs");
        $display("PASS 48 instruction and 60 data refill cases");
        $finish;
    end
endmodule
