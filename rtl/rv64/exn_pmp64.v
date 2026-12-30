// Sixteen entries, 56-bit physical addresses and a 4 KiB minimum region.
// All transactions are naturally aligned and contained within one page,
// including the critical-word-first line bursts and implicit PTE reads.
module exn_pmp64(
    input clk,rst,write,
    input [11:0] csr,
    input [63:0] data,
    output known,
    output [63:0] value,
    input [63:12] page,
    input machine,execute,store,
    output reg allow,
    output locked
);
    reg [7:0] cfg[0:15];
    // Preserve G-1 when software switches between TOR and NAPOT.
    reg [53:9] addr[0:15];
    wire [127:0] packed_cfg;
    wire [15:0] lock,match,grant;
    wire [3:0] idx=csr[3:0];
    wire is_cfg=csr==12'h3a0 || csr==12'h3a2;
    wire is_addr=csr[11:4]==8'h3b;
    assign known=is_cfg || is_addr;
    assign locked=|lock;
    assign value=is_cfg ? (csr[1] ? packed_cfg[127:64] : packed_cfg[63:0]) :
        {10'b0,addr[idx][53:10],addr[idx][9] && cfg[idx][4],{9{cfg[idx][4]}}};
    genvar i;
    generate for(i=0;i<16;i=i+1) begin : entry
        /* verilator lint_off UNUSEDSIGNAL */
        wire [7:0] next_cfg=data[(i%8)*8+:8];
        wire above;
        wire frozen;
        if(i==0) begin : first assign above=1; end
        else begin : lower assign above=page[55:12]>=addr[i-1][53:10]; end
        if(i==15) begin : last assign frozen=lock[i]; end
        else begin : tor assign frozen=lock[i] || (lock[i+1] && cfg[i+1][4:3]==1); end
        assign packed_cfg[i*8+:8]=cfg[i];
        assign lock[i]=cfg[i][7];
        wire [53:9] mask=addr[i] ^ (addr[i]+1'b1);
        /* verilator lint_on UNUSEDSIGNAL */
        wire napot=((page[55:12]^addr[i][53:10]) & ~mask[53:10])==0;
        assign match[i]=cfg[i][4] ? napot :
            cfg[i][3] && above && page[55:12]<addr[i][53:10];
        assign grant[i]=(machine && !lock[i]) ||
            (execute ? cfg[i][2] : store ? cfg[i][1] : cfg[i][0]);
        always @(posedge clk) begin
            if(rst) begin
                cfg[i]<=0;
                addr[i]<=0;
            end else if(write) begin
                if(is_addr && idx==i && !frozen) addr[i]<=data[53:9];
                if(is_cfg && csr[1]==(i>=8) && !lock[i])
                    cfg[i]<={next_cfg[7],2'b0,next_cfg[4],|next_cfg[4:3],
                             next_cfg[2],&next_cfg[1:0],next_cfg[0]};
            end
        end
    end endgenerate
    integer j;
    always @* begin
        allow=machine;
        for(j=15;j>=0;j=j-1)
            if(match[j] && page[63:56]==0) allow=grant[j];
    end
endmodule
