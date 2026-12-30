// Direct predictor checks in addition to the architectural PC oracle.
module exn_ftq64_tb;
    reg clk=0,rst=1,clear=0,accept=0,issue=0,trap=0,flush=0;
    reg mem_fault=0,store_push=0,store_done=0,store_error=0,retire=0;
    reg control=0,conditional=0,direction=0,call=0,pop=0;
    reg [15:1] pc=0;
    reg [20:1] destination=0,link=0;
    wire taken;
    wire [20:1] target;
    wire [20:0] ex_hint;
    exn_ftq64 dut(.*,.local_target(1'b1));

    task tick;
        begin
            #2 clk=1; #2 clk=0;
            accept=0; issue=0; flush=0; retire=0;
            trap=0; store_push=0; store_error=0; mem_fault=0;
            control=0; conditional=0; direction=0; call=0; pop=0;
        end
    endtask
    task reset;
        begin rst=1; tick; rst=0; end
    endtask
    task fetch;
        input [15:1] addr;
        begin pc=addr; accept=1; tick; end
    endtask

    // Independently vary history and feedback for deterministic allocation.
    reg train=0,actual=0,predicted=0;
    reg [1:0] used=0;
    reg [15:0] history=0;
    wire [1:0] provider;
    wire positive,alternate;
    wire [20:1] addr;
    exn_btb64 bp(.clk(clk),.rst(rst),.clear(clear),
        .index_pc(15'd8),.history(history),.ras_top(20'd99),.ras_valid(1'b0),
        .taken(positive),.target(addr),.provider(provider),.alternate(alternate),
        .train(train),.control(1'b1),.conditional(1'b1),.is_return(1'b0),
        .direction(actual),.local_target(1'b1),.source(15'd8),.destination(20'd77),
        .snapshot(history),.used(used),.predicted(predicted),.other(1'b0));
    integer i;
    initial begin
        reset;
        train=1; actual=1; tick;
        if(provider!==1 || !positive || addr!==77) $fatal(1,"short history allocation");
        used=1; predicted=1; actual=0; tick;
        train=0;
        if(provider!==2 || positive || alternate) $fatal(1,"long history priority");
        history=16'h100; #1;
        if(provider!==1) $fatal(1,"history folding");
        history=16'h101; #1;
        if(provider!==0) $fatal(1,"base selection");

        reset;
        // Seven groups in flight, then one in and one out each cycle.
        for(i=0;i<7;i=i+1) begin
            issue=i>=3; fetch(i);
        end
        for(i=7;i<64;i=i+1) begin
            if(dut.source[dut.resolve]!==i-3 || dut.source[dut.head]!==i-7)
                $fatal(1,"FTQ order %0d",i);
            issue=1; retire=1; fetch(i);
        end
        // A resolved branch keeps its token and drops the two younger
        // groups plus the next prediction. A trap drops its own token too.
        issue=1; flush=1; control=1; direction=1; tick;
        if(dut.tail!==14 || dut.resolve!==14) $fatal(1,"branch rewind");
        fetch(100); issue=1; trap=1; flush=1; tick;
        if(dut.tail!==14 || dut.resolve!==14) $fatal(1,"trap rewind");

        // Roll back a paired conditional and both younger groups at B.
        reset;
        fetch(8); fetch(9); fetch(10);
        issue=1; control=1; conditional=1; direction=1; tick;
        store_push=1; issue=1; tick;
        issue=1; tick;
        if(dut.history!==1) $fatal(1,"resolved history");
        mem_fault=1; store_error=1; flush=1; tick;
        if(dut.history!==0 || dut.tail!==0 || dut.resolve!==0 || dut.train)
            $fatal(1,"late store recovery");

        // Learn a return only at retirement. A later call changes the
        // predicted target without retraining the return instruction.
        reset;
        fetch(10); fetch(12); fetch(20);
        issue=1; control=1; call=1; link=41; direction=1; tick;
        issue=1; control=1; call=1; link=42; direction=1; tick;
        issue=1; control=1; pop=1; destination=42; direction=1; flush=1; tick;
        if(dut.depth!==1 || dut.predictor.valid!==0) $fatal(1,"early training or RAS depth");
        pc=20;
        retire=1; tick; retire=1; tick; retire=1; tick; tick;
        if(taken!==0) $fatal(1,"held prediction changed");
        fetch(20);
        if(ex_hint[20]!==0) $fatal(1,"held prediction lost");
        issue=1; control=1; pop=1; destination=41; direction=1; flush=1; tick;
        if(dut.depth!==0) $fatal(1,"pop failed");
        fetch(14);
        issue=1; control=1; call=1; link=77; direction=1; flush=1; tick;
        pc=20; #1;
        if(!taken || target!==77) $fatal(1,"return target");
        clear=1; flush=1; trap=1; issue=1; tick;
        if(dut.depth!==0 || taken || positive || provider!==0) $fatal(1,"invalidation");
        $display("PASS FTQ wrap, hold, fault recovery, retirement, RAS and TAGE");
    end
endmodule
