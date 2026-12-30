// Three ordered beats separate the next fetch target from instruction consumption.
// Only the shared walker can authorize the first beat of a new virtual page.
// A speculative fault travels with its beat and is invisible until consumed.
module exn_fetch64 #(
    parameter PREFETCH=1, L1_BITS=10
)(
    input clk,rst,redirect,invalidate,shoot,hint,
    input [20:3] predicted,
    input [1:0] priv,
    input [63:0] pc,
    input consume,
    input [3:0] step,
    output ready, fault, access, split, pair_ok,
    output [63:0] window,
    output request,
    output [63:0] address,
    input complete,failed,bus_error,
    input [63:3] physical,
    input [63:0] refill,
    // The walker can re-probe a translated address and refill a whole line.
    input probe,fill,last,way,
    input [63:3] line_addr,
    input [63:0] line_data,
    output hit,selected,
    output [63:0] cached
);
    localparam SYNC=0, PROBE=1, CHECK=2, MISS=3;
    reg [1:0] state;
    reg [63:3] cursor;
    reg [1:0] count;
    reg [65:0] head,tail,third;
    reg page_valid;
    reg [51:0] vpn,ppn;
    reg [1:0] page_priv;
    wire [63:3] target=state==SYNC ? pc[63:3] : cursor;
    wire known=page_valid && page_priv==priv && vpn==target[63:12];
    wire launch=!probe && !fill && (state==SYNC || state==PROBE) && count!=3 &&
                (PREFETCH || count==0 || (pc[2:0]==6 && count==1));
    wire returning=state==MISS && complete;
    // Only the critical response authorizes a virtual page.
    wire install=returning && !failed && physical>=61'h10000000;
    // Pipeline successive lookups within a page while there is queue space.
    // Speculatively probe the BTB target before EX redirect is known. Only
    // an accepted prediction can claim the response on the next cycle.
    wire [63:3] following=cursor+1'b1;
    wire stream=PREFETCH && !probe && !fill && state==CHECK && count<2 && !(&cursor[11:3]);
    wire [63:3] branch={pc[63:21],predicted};
    wire early=!probe && !fill && hint && ready && page_valid && page_priv==priv &&
               vpn==branch[63:12] && !install;
    wire [11:3] index=early ? branch[11:3] : stream ? following[11:3] : target[11:3];
    exn_l1_64 #(.INDEX_BITS(L1_BITS)) icache(
        .clk(clk),.clear(rst || invalidate),.lookup(probe || (launch && known) || stream || early),
        .fill(fill),.last(last),.way(way),.selected(selected),
        .addr((probe || fill) ? line_addr : {ppn,index}),.data(line_data),.word(cached),.hit(hit));
    assign request=state==MISS;
    assign address={cursor,3'b0};
    // Feed consecutive wrapped beats directly into free queue entries.
    // A wrap to the start of this line is not the next sequential beat.
    wire bypass=PREFETCH && fill && state==PROBE && count<3 && known &&
                line_addr=={ppn,cursor[11:3]};
    wire push=(state==CHECK && hit) || returning || bypass;
    wire [65:0] entry=returning ? {failed,bus_error,refill} :
                      {2'b0,bypass ? line_data : cached};
    wire pop=consume && ({1'b0,pc[2:0]}+step>=4'd8);
    /* verilator lint_off UNUSEDSIGNAL */
    wire [127:0] shifted={tail[63:0],head[63:0]} >> {pc[2:1],4'b0};
    /* verilator lint_on UNUSEDSIGNAL */
    assign window=shifted[63:0];
    wire cross_beat=pc[2:0]==6 && window[1:0]==3 && !head[65];
    assign ready=count!=0 && (!cross_beat || count>1);
    assign split=cross_beat && tail[65];
    assign fault=head[65] || split;
    assign access=split ? tail[64] : head[64];
    assign pair_ok=pc[2:0]==0 || (count>1 && !tail[65]);

    always @(posedge clk) begin
        if(rst || invalidate || shoot) page_valid<=0;
        else if(install && !redirect) begin
            page_valid<=1;
            vpn<=cursor[63:12]; ppn<=physical[63:12]; page_priv<=priv;
        end
        if(rst || redirect) begin
            count<=0;
            state<=!rst && consume && early ? CHECK : SYNC;
            cursor<=branch;
        end else begin
            if(launch) begin
                cursor<=target;
                state<=early ? PROBE : known ? CHECK : MISS;
            end
            if(state==CHECK && !hit) state<=MISS;
            if(push) begin
                state<=stream && !early ? CHECK : PROBE;
                cursor<=following;
            end
            // The queue cannot grow beyond three. A fault in the next page
            // does not prevent a compressed instruction at offset six.
            if(pop) begin
                head<=tail;
                tail<=third;
            end
            if(push) case(count-{1'b0,pop})
                0: head<=entry;
                1: tail<=entry;
                default: third<=entry;
            endcase
            count<=count+{1'b0,push}-{1'b0,pop};
        end
    end
endmodule
