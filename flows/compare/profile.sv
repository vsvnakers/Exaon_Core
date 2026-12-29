// Observe only the benchmark window, delimited by the two mcycle CSR reads.
module ex_profile(
    input logic clk, rst, ex_valid, ex_transfer, ex_mext, ex_ready_value,
        id_advance, ex2_transfer, redirect_any, mem_ready, id_valid, data_stall, if_hold_fetch,
        perf_icache_miss, perf_dcache_miss, perf_branch_resolved, perf_branch_mispred,
    input logic [31:0] ex_inst
);
    logic active;
    int unsigned dual, issued, redirects, mem_wait, mul_wait, div_wait, raw_wait,
        control_wait, id_empty, imiss, dmiss, branches, mispred;
    always_ff @(posedge clk) begin
        if (rst) begin
            active <= 0;
            dual <= 0; issued <= 0; redirects <= 0; mem_wait <= 0; mul_wait <= 0; div_wait <= 0;
            raw_wait <= 0; control_wait <= 0; id_empty <= 0;
            imiss <= 0; dmiss <= 0; branches <= 0; mispred <= 0;
        end else begin
            if (active) begin
                // A taken slot-1 branch can annul a speculative ALU tail.
                if (ex2_transfer) dual <= dual + 1;
                if (id_advance) issued <= issued + 1;
                else if (redirect_any) redirects <= redirects + 1;
                else if (!mem_ready) mem_wait <= mem_wait + 1;
                else if (ex_valid && ex_mext && (!ex_ready_value || (id_valid && data_stall))) begin
                    if (ex_inst[14]) div_wait <= div_wait + 1;
                    else mul_wait <= mul_wait + 1;
                end else if (id_valid && data_stall) raw_wait <= raw_wait + 1;
                else if (if_hold_fetch || id_valid) control_wait <= control_wait + 1;
                else id_empty <= id_empty + 1;
                if (perf_icache_miss) imiss <= imiss + 1;
                if (perf_dcache_miss) dmiss <= dmiss + 1;
                if (perf_branch_resolved) branches <= branches + 1;
                if (perf_branch_mispred) mispred <= mispred + 1;
            end
            if (ex_transfer && ex_inst[31:12] == 20'hb0002 && ex_inst[6:0] == 7'h73)
                active <= !active;
        end
    end
    final begin
        $display("issued=%0d redirects=%0d mem_wait=%0d mul_wait=%0d div_wait=%0d raw_wait=%0d control_wait=%0d id_empty=%0d imiss=%0d dmiss=%0d branches=%0d mispred=%0d dual=%0d",
            issued, redirects, mem_wait, mul_wait, div_wait, raw_wait, control_wait,
            id_empty, imiss, dmiss, branches, mispred, dual);
    end
endmodule
bind exn_core ex_profile counters (.*);
