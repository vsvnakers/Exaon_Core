// Stream scoreboard independent of the queue's request and redirect arithmetic.
module exn_ifetch_tb;
    reg clk=0, rst=1, pending=0;
    always #5 clk=!clk;
    reg [31:0] rng=32'h395e80a1, saved, expected=32'h80000000;
    wire redirect = rng[4:0]==0;
    wire predict = rng[7:5]==0, predict2 = rng[10:8]==0;
    wire accept = |rng[12:11], pair = rng[13];
    wire ready = |rng[15:14], respond = pending && |rng[17:16];
    wire wide = saved[3:2]!=3 && rng[18];
    wire [31:0] target = {16'h8000,rng[31:19],3'b010};
    wire [31:0] target2 = {16'h8000,rng[30:18],3'b110};
    wire [31:0] restart = {16'h8000,rng[29:17],3'b000};
    wire request, valid, valid2, compressed, compressed2;
    wire [31:0] address, pc, raw, raw2;
    wire [30:0] pc2;
    // Every eight bytes: compressed NOP, a straddling ADDI, compressed NOP.
    function automatic [31:0] word_at(input [31:0] addr);
        word_at = addr[2] ? {16'h0001,addr[15:3],3'b000} : 32'h00930001;
    endfunction
    function automatic [31:0] instruction(input [31:0] addr);
        instruction = addr[2:1]==1 ? {addr[15:3],3'b000,16'h0093} : 32'h1;
    endfunction
    exn_ifetch dut(
        .clk,.rst,.hold_fetch(rng[21]),.ext_redirect(redirect),.ext_redirect_pc(restart),
        .bpu_pred_taken(predict),.bpu_pred_target(target),.bpu2_taken(predict2),
        .bpu2_target(target2),.bpu2_pc_hw(pc2),.ic_next_word(word_at(saved+4)),
        .ic_wide(wide),.ic_req_valid(request),.ic_req_ready(ready),.ic_req_addr(address),
        .ic_resp_valid(respond),.ic_resp_rdata(word_at(saved)),.ic_resp_err(2'b00),
        .out_valid(valid),.out_ready(accept),.out_pc(pc),.out_raw_inst(raw),
        .out_is_rvc(compressed),.out2_ready(pair),.out2_valid(valid2),
        .out2_raw_inst(raw2),.out2_is_rvc(compressed2)
    );
    integer issued=0, fast=0, dropped=0;
    reg [31:0] next_pc;
    initial begin
        repeat (2) @(negedge clk);
        rst=0;
        repeat (12000) begin
            @(posedge clk);
            if (redirect) begin
                if (valid || valid2 || request) $fatal(1,"redirect not exclusive");
                expected=restart;
                if (pending && !respond) dropped=dropped+1;
            end else if (valid && accept) begin
                if (pc!==expected || raw!==instruction(expected)) $fatal(1,"head at %h",expected);
                issued=issued+1;
                next_pc=expected+(compressed ? 2 : 4);
                if (predict) expected=target;
                else if (valid2 && pair) begin
                    if ({pc2,1'b0}!==next_pc || raw2!==instruction(next_pc))
                        $fatal(1,"tail at %h",next_pc);
                    expected=predict2 ? target2 : next_pc+(compressed2 ? 2 : 4);
                end else expected=next_pc;
                if ((predict || (valid2 && pair && predict2)) && request && ready) begin
                    if (address!=={expected[31:2],2'b00}) $fatal(1,"fast address");
                    fast=fast+1;
                end
            end
            if (request && ready) begin
                if (pending && !respond) $fatal(1,"overlapping request");
                saved<=address;
                pending<=1;
            end else if (respond) pending<=0;
            @(negedge clk);
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
        end
        if (issued<2000 || fast<50 || dropped<10) $fatal(1,"insufficient activity");
        $display("PASS IF stream: %0d issues, %0d fast redirects, %0d pending drops",issued,fast,dropped);
        $finish;
    end
endmodule
