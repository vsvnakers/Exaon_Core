// Single-hart private L2 and shared L3. Write through, no write allocate.
// Read-only clients share physical lines. Same-ID AXI returns in AR order.
// One cycle for synchronous array reads, then hit, merge or allocate.
module exn_outer64 #(
    parameter int L2_BITS=12, L3_BITS=15, // log2 of 64-byte lines
    parameter bit PREFETCH=1
)(
    input logic clk,rst,block_new,
    output logic idle,
    input logic invalidate,
    input logic [L3_BITS+5:6] invalidate_line,
    input logic cpu_valid,
    output logic cpu_ready,
    input logic [63:6] cpu_line,
    input logic [2:0] cpu_prot,
    output logic cpu_rsp,
    input logic cpu_take,
    output logic [511:0] cpu_data,
    output logic [7:0] cpu_errors,
    input logic dev_valid,
    output logic dev_ready,
    input logic [63:6] dev_line,
    output logic dev_rsp,
    input logic dev_take,
    output logic [511:0] dev_data,
    output logic dev_error,
    output logic arvalid,
    input logic arready,
    output logic [63:6] arline,
    output logic [2:0] arprot,
    input logic rvalid,rlast,rerror,
    output logic rready,
    input logic [63:0] rdata
);
    localparam int N2=1<<L2_BITS, N3=1<<L3_BITS;
    typedef logic [63:6] line_t;
    // Sweep the valid RAMs at reset. Keeping a synchronous one-bit array
    // avoids a reset network driving tens of thousands of flops.
    logic v2[N2],v3[N3];
    logic clearing;
    logic [L3_BITS-1:0] clear_index;
    initial begin
        if(L3_BITS<L2_BITS || L3_BITS>20 || L2_BITS<1) $fatal(1,"cache index widths");
    end
    logic [63:6+L2_BITS] tag2[N2],t2;
    logic [63:6+L3_BITS] tag3[N3],t3;
    logic [511:0] data2[N2],data3[N3],d2,d3;
    logic live2,live3;

    // A miss owns a line, four device completion bits and one CPU bit.
    // head, send and tail respectively track R, AR and new allocations.
    line_t address[4];
    logic [2:0] protection[4];
    logic [4:0] clients[4];
    logic [3:0] valid;
    logic [1:0] head,send,tail;
    logic [2:0] unsent;
    logic [2:0] beat;
    logic [447:0] partial;
    logic [7:0] errors;
    assign arvalid=unsent!=0;
    assign arline=address[send];
    assign arprot=protection[send];
    wire sent=arvalid && arready;

    // Device results retire in request order even when hits pass a miss.
    logic [511:0] responses[4];
    logic [3:0] complete,failed;
    logic [1:0] rd,wr;
    logic [2:0] count;
    logic cpu_busy,prefer_dev;
    assign dev_rsp=complete[rd];
    assign dev_data=responses[rd];
    assign dev_error=failed[rd];
    wire pop=dev_rsp && dev_take;

    logic lookup,pf_pending,pf,device;
    line_t line,pf_line;
    logic [2:0] prot,pf_prot;
    logic [1:0] slot;
    wire hit2=!device && live2 && t2==line[63:6+L2_BITS];
    wire hit3=live3 && t3==line[63:6+L3_BITS];
    wire hit=hit2 || hit3;
    wire [511:0] hit_data=hit2 ? d2 : d3;
    wire [4:0] client=pf ? 5'b0 : device ? 5'b1<<slot : 5'b10000;
    logic merge;
    logic [1:0] match_id;
    always @* begin
        merge=0; match_id=0;
        for(int i=0;i<4;i++) if(valid[i] && line==address[i]) begin
            merge=1; match_id=i[1:0];
        end
    end
    wire invalid_device=device && line<58'h2000000;
    wire allocate=lookup && !hit && !merge && !invalid_device;
    wire merged=lookup && !hit && merge && !invalid_device;
    // Serialize only the tag publication cycle against an in-flight lookup.
    // An error on any beat prevents allocation in either array.
    assign rready=valid[head] && !(lookup && (rlast || beat==7));
    wire receive=rready && rvalid;
    wire finish=receive && (rlast || beat==7);
    wire [511:0] refill={rdata,partial};
    wire [7:0] bad=(rlast!=(beat==7)) ? 8'hff : errors | ({7'b0,rerror}<<beat);
    wire install=finish && bad==0;
    wire line_for_core=clients[head][4] || clients[head]==0;
    assign idle=!clearing && !lookup && valid==0 && !cpu_busy;
    wire grant=!rst && !clearing && !lookup && !finish && !block_new && !invalidate && !valid[tail];
    wire want_dev=dev_valid && count<4;
    wire want_cpu=cpu_valid && !cpu_busy;
    assign cpu_ready=grant && !cpu_busy && !(want_dev && prefer_dev);
    assign dev_ready=grant && count<4 && !(want_cpu && !prefer_dev);
    wire take_cpu=cpu_valid && cpu_ready;
    wire take_dev=dev_valid && dev_ready;
    wire take_pf=grant && !want_cpu && !want_dev && pf_pending;
    wire launch=take_cpu || take_dev || take_pf;
    wire [63:6] incoming=take_cpu ? cpu_line : take_dev ? dev_line : pf_line;

    wire promote=lookup && !device && !hit2 && hit3;
    line_t refill_line;
    assign refill_line=address[head];
    wire [63:6] l2_line=promote ? line : refill_line;
    always_ff @(posedge clk) begin
        if(launch) begin
            t2<=tag2[incoming[L2_BITS+5:6]]; live2<=v2[incoming[L2_BITS+5:6]];
            t3<=tag3[incoming[L3_BITS+5:6]]; live3<=v3[incoming[L3_BITS+5:6]];
            d2<=data2[incoming[L2_BITS+5:6]];
            d3<=data3[incoming[L3_BITS+5:6]];
        end
        if(rst) begin
            clearing<=1;
            clear_index<=0;
        end else if(clearing) begin
            v2[clear_index[L2_BITS-1:0]]<=0;
            v3[clear_index]<=0;
            clear_index<=clear_index+1'b1;
            if(&clear_index) clearing<=0;
        end else if(invalidate) begin
            // Conservative index eviction also handles partial stores.
            v2[invalidate_line[L2_BITS+5:6]]<=0;
            v3[invalidate_line[L3_BITS+5:6]]<=0;
        end else begin
            if(promote || (install && line_for_core)) begin
                v2[l2_line[L2_BITS+5:6]]<=1;
                tag2[l2_line[L2_BITS+5:6]]<=l2_line[63:6+L2_BITS];
                data2[l2_line[L2_BITS+5:6]]<=promote ? d3 : refill;
            end
            if(install) begin
                v3[refill_line[L3_BITS+5:6]]<=1;
                tag3[refill_line[L3_BITS+5:6]]<=refill_line[63:6+L3_BITS];
                data3[refill_line[L3_BITS+5:6]]<=refill;
            end
        end
    end

    always_ff @(posedge clk) begin
        if(rst) begin
            valid<=0; unsent<=0; head<=0; send<=0; tail<=0;
            beat<=0; errors<=0; lookup<=0; pf_pending<=0;
            cpu_busy<=0; cpu_rsp<=0; count<=0; rd<=0; wr<=0;
            complete<=0; prefer_dev<=0;
        end else begin
            lookup<=launch;
            if(launch) begin
                line<=incoming;
                slot<=wr; pf<=take_pf; device<=take_dev;
                prot<=take_cpu ? cpu_prot : take_dev ? 3'b0 : pf_prot;
            end
            if(take_cpu || take_dev) prefer_dev<=take_cpu;
            if(take_pf || block_new || invalidate) pf_pending<=0;
            if(take_cpu) begin
                cpu_busy<=1;
                // Never speculate across a 4 KiB translation/PMP boundary.
                pf_pending<=PREFETCH && !(&cpu_line[11:6]);
                pf_line<=cpu_line+1'b1; pf_prot<=cpu_prot;
            end
            if(cpu_rsp && cpu_take) begin cpu_rsp<=0; cpu_busy<=0; end
            count<=count+{2'b0,take_dev}-{2'b0,pop};
            if(take_dev) wr<=wr+1'b1;
            if(pop) begin complete[rd]<=0; rd<=rd+1'b1; end
            if(lookup && invalid_device) begin
                complete[slot]<=1; failed[slot]<=1; responses[slot]<=0;
            end else if(lookup && hit && !pf) begin
                if(device) begin
                    complete[slot]<=1; failed[slot]<=0; responses[slot]<=hit_data;
                end else begin
                    cpu_rsp<=1; cpu_data<=hit_data; cpu_errors<=0;
                end
            end
            if(merged) clients[match_id]<=clients[match_id] | client;
            if(allocate) begin
                valid[tail]<=1;
                address[tail]<=line; protection[tail]<=prot; clients[tail]<=client;
                tail<=tail+1'b1;
            end
            unsent<=unsent+{2'b0,allocate}-{2'b0,sent};
            if(sent) send<=send+1'b1;
            if(receive) begin
                if(beat!=7) partial[beat*64+:64]<=rdata;
                beat<=beat+1'b1;
                errors[beat]<=rerror;
            end
            if(finish) begin
                beat<=0; errors<=0;
                valid[head]<=0;
                head<=head+1'b1;
                if(clients[head][4]) begin
                    cpu_rsp<=1; cpu_data<=refill; cpu_errors<=bad;
                end
                for(int i=0;i<4;i++) if(clients[head][i]) begin
                    complete[i]<=1; failed[i]<=|bad; responses[i]<=refill;
                end
            end
        end
    end
endmodule
