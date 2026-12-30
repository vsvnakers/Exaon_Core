// Random backpressure, predicted redirects, cancelled refills and page edges.
// An independent byte stream is the oracle, including for mixed-length pairs.
module exn_fetch64_tb #(parameter PREFETCH=1);
    reg clk=0,rst=1,redirect=0,shoot=0,invalidate=0,hint=0,consume=0,complete=0;
    reg [63:0] pc=64'h180000ff8, next_pc;
    reg [3:0] step=0;
    reg [31:0] rng=32'h32f154a1;
    reg [15:0] epoch=0;
    wire [63:0] address,window;
    wire request,ready,fault,access,split,pair_ok;
    wire [20:3] predicted=next_pc[20:3];
    // Pages 3 and 7 inject page and bus faults respectively.
    function automatic unmapped(input [63:0] a);
        unmapped=&a[13:12];
    endfunction
    function automatic [15:0] half(input [63:0] a);
        half=a[16:1]*16'h365b;
    endfunction
    function automatic [63:0] bytes8(input [63:0] a);
        bytes8={half(a+6),half(a+4),half(a+2),half(a)};
    endfunction
    wire [63:0] expected=bytes8(pc)^{4{epoch}};
    wire [63:0] refill=bytes8(address)^{4{epoch}};
    // Randomly delay each beat of a four-beat wrapping refill. There
    // is only one outstanding burst, even after a killed prediction.
    reg [2:0] remaining=0;
    reg [63:3] next_line,sampled;
    reg victim=0,send=0;
    wire [63:3] line_addr=remaining!=0 ? next_line : address[63:3];
    wire fill=send || (complete && !unmapped(address));
    wire [63:0] line_data=bytes8({line_addr,3'b0})^{4{epoch}};
    wire hit;
    wire wide=expected[1:0]==3;
    wire crosses=!unmapped(pc) && wide && pc[11:0]==4094 && unmapped(pc+2);
    exn_fetch64 #(.PREFETCH(PREFETCH)) dut(
        .clk(clk),.rst(rst),.redirect(redirect),.invalidate(invalidate),.shoot(shoot),
        .hint(hint),.predicted(predicted),.priv(2'd1),.pc(pc),.consume(consume),.step(step),
        .ready(ready),.fault(fault),.access(access),.split(split),.pair_ok(pair_ok),
        .window(window),.request(request),.address(address),.complete(complete),
        .probe(1'b0),.fill(fill),.last(remaining==1),.way(victim),.line_addr(line_addr),
        .line_data(line_data),.hit(hit),.selected(),.cached(),
        .failed(unmapped(address)),.bus_error(address[14]),.physical(address[63:3]),.refill(refill));
    integer n,accepted=0,pairs=0,predictions=0,faults=0,splits=0,cancels=0,hits=0,bypasses=0;
    initial begin
        #2 clk=1; #2 clk=0; rst=0;
        for(n=0;n<50000;n=n+1) begin
            rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
            #1;
            complete=remaining==0 && request && rng[1];
            send=remaining!=0 && rng[3];
            #1;
            if(hit) hits=hits+1;
            if(dut.bypass) bypasses=bypasses+1;
            consume=ready && rng[2] && !fault;
            hint=rng[6:4]==2;
            redirect=(ready && fault) || rng[11:7]==0 || (consume && hint);
            if(redirect && !(consume && hint)) consume=0;
            invalidate=redirect && !consume && rng[12];
            shoot=redirect && !consume && rng[13];
            if(complete && redirect) cancels=cancels+1;
            if(consume && hint) predictions=predictions+1;
            if(ready) begin
                if(fault!==(unmapped(pc) || crosses) || split!==crosses ||
                   (fault && access!==pc[14])) $fatal(1,"bad fault at %h",pc);
                if(fault) faults=faults+1;
                if(split) splits=splits+1;
                if(!fault && (window[15:0]!==expected[15:0] ||
                   (wide && window[31:0]!==expected[31:0]) ||
                   (pair_ok && window!==expected))) $fatal(1,"bad window at %h",pc);
            end
            step=wide ? 4 : 2;
            if(consume) begin
                accepted=accepted+1;
                if(pair_ok && rng[14]) begin
                    step=step+((wide ? expected[33:32] : expected[17:16])==3 ? 4 : 2);
                    pairs=pairs+1;
                end
            end
            next_pc=pc+step;
            if(redirect) begin
                next_pc={pc[63:15],rng[29:16],1'b0};
                if(rng[30]) next_pc[11:0]=12'hffe;
            end
            #1 sampled=line_addr; #1 clk=1; #2 clk=0;
            if(redirect) remaining=0;
            else if(send || (complete && !unmapped(address))) begin
                next_line={sampled[63:6],sampled[5:3]+3'd1};
                remaining=remaining-1'b1;
                if(remaining==0) victim=!victim;
            end
            if(consume || redirect) pc=next_pc;
            if(invalidate) epoch=epoch+1'b1;
        end
        if(accepted<1000 || pairs<100 || predictions<100 || faults<10 ||
           splits<5 || cancels<5 || hits<10 || (PREFETCH && bypasses<10)) $fatal(1,"missing fetch coverage");
        $display("PASS fetch prefetch=%0d accepted=%0d pairs=%0d predictions=%0d faults=%0d splits=%0d cancels=%0d hits=%0d bypasses=%0d",
            PREFETCH,accepted,pairs,predictions,faults,splits,cancels,hits,bypasses);
    end
endmodule
