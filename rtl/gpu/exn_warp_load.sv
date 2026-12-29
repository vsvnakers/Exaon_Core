// Standalone 32-lane aligned uint32 gather for the exn_soc GPU master port.
// One warp and one line in flight. Invalid lanes never issue MMIO traffic.
// The caller holds the descriptor until acceptance and consumes one response.
module exn_warp_load import exn_bus_pkg::*; (
    input logic clk,rst_n,
    input logic valid, output logic ready,
    input logic [31:0] active,
    input logic [31:0][31:0] address,
    output logic done, input logic accept,
    output logic [31:0][31:0] result, output logic [31:0] fault,
    output logic [5:0] lines,unique_words, output logic [31:0] stalls,
    output req_t gpu, input rsp_t gpu_rsp
);
    typedef enum logic [2:0] {IDLE,SELECT_LINE,SEND,RECEIVE,RETURN_DATA} state_t;
    state_t state;
    logic [31:0][31:0] addr;
    logic [31:0] pending,group,return_mask,match_word,invalid;
    logic [27:0] selected,line;
    logic [1:0] beat;
    wire [31:0] leader=pending & (~pending+1);
    always_comb begin
        selected=0;
        for (int i=0;i<32;i++) begin
            if (leader[i]) selected |= addr[i][31:4];
            invalid[i]=address[i][31:26]!=6'b100000 || address[i][1:0]!=0;
            group[i]=pending[i] && addr[i][31:4]==line;
            match_word[i]=return_mask[i] && addr[i][3:2]==beat;
        end
        gpu='0;
        gpu.arvalid=state==SEND;
        gpu.ar.addr={line,4'b0};
        gpu.ar.id=1; gpu.ar.len=3; gpu.ar.size=2;
        gpu.rready=state==RECEIVE;
        ready=state==IDLE;
        done=state==RETURN_DATA;
    end
    always_ff @(posedge clk) begin
        if (!rst_n) state<=IDLE;
        else case (state)
            IDLE: if (valid) begin
                pending<=active & ~invalid; fault<=active & invalid;
                addr<=address; result<='0; lines<=0; unique_words<=0; stalls<=0;
                state<=SELECT_LINE;
            end
            SELECT_LINE: begin
                line<=selected;
                state<=|pending ? SEND : RETURN_DATA;
            end
            SEND: if (gpu_rsp.arready) begin
                // Retire lanes from request selection on AR acceptance.
                // Keep their response routing separate while the priority
                // encoder selects the next line during the current burst.
                return_mask<=group;
                pending<=pending & ~group;
                beat<=0; lines<=lines+1; state<=RECEIVE;
            end else stalls<=stalls+1;
            RECEIVE: if (gpu_rsp.rvalid) begin
                if (gpu_rsp.rid!=1 || gpu_rsp.rresp!=0 || gpu_rsp.rlast!=(beat==3))
                    fault<=fault | return_mask;
                for (int i=0;i<32;i++) if (match_word[i]) result[i]<=gpu_rsp.rdata;
                if (|match_word) unique_words<=unique_words+1;
                if (gpu_rsp.rlast) begin
                    line<=selected;
                    state<=|pending ? SEND : RETURN_DATA;
                end else beat<=beat+1;
            end else stalls<=stalls+1;
            RETURN_DATA: if (accept) state<=IDLE;
            default: state<=IDLE;
        endcase
    end
endmodule
