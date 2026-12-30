// Small fetch-block predictor. Results are hints, checked against the full
// resolved PC in EX. Only targets in the same 2 MiB region are installed.
module exn_btb64(
    input clk,rst,clear,
    input [15:1] index_pc,
    output taken,
    output [20:1] target,
    input train, direction, local_target,
    input [15:1] source,
    input [20:1] destination
);
    reg [31:0] valid;
    reg [9:0] tag[0:31];
    reg [1:0] counter[0:31];
    reg [19:0] targets[0:31];
    wire [4:0] r=index_pc[5:1]^index_pc[10:6], w=source[5:1]^source[10:6];
    assign target=targets[r];
    assign taken=valid[r] && tag[r]==index_pc[15:6] && counter[r][1];
    wire match=valid[w] && tag[w]==source[15:6];
    wire [1:0] old=counter[w];
    always @(posedge clk) begin
        if(rst || clear) valid<=0;
        else if(train) begin
            if(direction) begin
                valid[w]<=local_target;
                tag[w]<=source[15:6];
                targets[w]<=destination;
                counter[w]<=!match ? 2 : old==3 ? old : old+1'b1;
            end else if(match && old!=0) counter[w]<=old-1'b1;
        end
    end
endmodule
