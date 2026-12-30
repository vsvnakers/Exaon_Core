// Standalone P15 timing experiment. Register the issue window's outputs
// at the EX boundary. Inputs receive the standard 20% IO delay. Neither
// ROB read muxes, FP state nor the FMA itself are inside this block.
module x1_fp_issue import x1_pkg::*; (
    input logic clk,rst,flush,enable,
    input logic [2:0] frm,
    input logic [7:0] head,
    input logic [8:0] used,
    input ins_t ins[8],
    input logic [7:0] done,waiting,fault,
    input word_t results[8],regs[32],
    input logic accept,returning,
    input logic [7:0] dest,
    input word_t value,
    output fp_request_t request_q,
    output logic issue_q,illegal_q,
    output logic [7:0] slot_q,store_ready_q,
    output word_t store_data_q[8]
);
    fp_request_t request;
    logic issue,illegal;
    logic [7:0] slot,store_ready;
    word_t store_data[8];
    x1_fp_queue window(.*);
    always_ff @(posedge clk) begin
        request_q<=request;
        issue_q<=issue;
        illegal_q<=illegal;
        slot_q<=slot;
        store_ready_q<=store_ready;
        store_data_q<=store_data;
    end
endmodule
