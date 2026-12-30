// Keep the stand-alone CPU interface independent of cache lookahead.
// The external instruction source supplies a 64-bit window at pc.
module exn_core64 #(
    parameter [63:0] RESET_PC=64'h80000000,
    parameter PRIV=0
)(
    input clk,rst,
    output fetch_valid,
    output [63:0] pc,
    input fetch_ready,fetch_fault,fetch_access,fetch_split,
    input [63:0] fetch_data,
    input pair_ok,
    output data_valid,
    output [63:0] data_addr,data_wdata,
    output [7:0] data_wstrb,
    output [1:0] data_size,
    input data_ready,data_fault,data_access,
    input [63:0] data_rdata,
    output [5:0] atomic_op,
    output halted,
    output [3:0] cause,
    output [63:0] debug_a0,
    input [63:0] timer,
    input mtip,msip,meip,seip,
    output [63:0] satp,status,
    output [1:0] priv,
    output flush,translation_flush,invalidate,
    output retire,dual,user_retire
);
    /* verilator lint_off PINCONNECTEMPTY */
    exn_pipe64 #(.RESET_PC(RESET_PC),.PRIV(PRIV)) cpu(
        .clk(clk),.rst(rst),.pc(pc),
        .fetch_valid(fetch_valid),.fetch_ready(fetch_ready),.fetch_data(fetch_data),
        .fetch_fault(fetch_fault),.fetch_access(fetch_access),.fetch_split(fetch_split),
        .fetch_redirect(),.fetch_step(),.fetch_hint(),.fetch_target(),.pair_ok(pair_ok),
        .load_hint(),.load_guess(),.data_valid(data_valid),.data_addr(data_addr),
        .data_wdata(data_wdata),.data_wstrb(data_wstrb),.data_size(data_size),
        .store_pc(),.sb_pc(64'b0),.sb_addr(64'b0),.sb_accept(),.sb_commit(),
        .fast_data(64'b0),.fast_load(1'b0),.store_push(1'b0),.store_done(1'b0),.store_error(1'b0),
        .data_ready(data_ready),.data_fault(data_fault),.data_access(data_access),
        .data_rdata(data_rdata),.atomic_op(atomic_op),.halted(halted),.cause(cause),
        .debug_a0(debug_a0),.timer(timer),.mtip(mtip),.msip(msip),.meip(meip),.seip(seip),
        .page(52'd0),.machine(1'b1),.execute(1'b0),.protect_write(1'b0),.allow(),.locked(),
        .satp(satp),.status(status),.priv(priv),.flush(flush),
        .translation_flush(translation_flush),.invalidate(invalidate),
        .retire(retire),.dual(dual),.user_retire(user_retire));
    /* verilator lint_on PINCONNECTEMPTY */
endmodule
