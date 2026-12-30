// Four write-through stores, oldest first on AXI. A failed B response
// discards all younger entries before any of them can reach AW or W.
module exn_store64(
    input clk,rst,push,done,error,
    input [63:0] pc,addr,data,
    input [7:0] strb,
    input [1:0] size,
    output [63:0] head_pc,head_addr,head_data,
    output [7:0] head_strb,
    output full,more,covered,
    output reg [63:0] bypass
);
    reg [63:0] locations[0:3],values[0:3],pcs[0:3];
    reg [7:0] masks[0:3];
    reg [1:0] front,back;
    reg [2:0] count /* verilator public_flat_rd */;
    assign full=count==4;
    assign more=count>1;
    assign head_addr=locations[front];
    assign head_data=values[front];
    assign head_strb=masks[front];
    assign head_pc=pcs[front];
    always @(posedge clk) begin
        if(rst || error) begin
            front<=0; back<=0; count<=0;
        end else begin
            if(push) begin
                locations[back]<=addr;
                values[back]<=data;
                masks[back]<=strb;
                pcs[back]<=pc;
                back<=back+1'b1;
            end
            if(done) front<=front+1'b1;
            count<=count+{2'b0,push}-{2'b0,done};
        end
    end

    // Forward only complete loads. A partial overlap waits for the writes
    // to drain and probes the cache again. Newer bytes override older ones.
    wire [7:0] need=(8'hff>>(8-(1<<size)))<<addr[2:0];
    reg [7:0] found;
    reg [1:0] index;
    integer i,j;
    always @* begin
        found=0; bypass=0; j=0;
        for(i=0;i<4;i=i+1) begin
            index=front+i[1:0];
            if(count>i[2:0] && locations[index][63:3]==addr[63:3]) begin
                found=found | masks[index];
                for(j=0;j<8;j=j+1)
                    if(masks[index][j]) bypass[j*8+:8]=values[index][j*8+:8];
            end
        end
    end
    assign covered=(found & need)==need;
endmodule
