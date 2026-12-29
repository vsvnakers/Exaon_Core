// Simulation-only. Use the same CSR-delimited window as profile.sv. Events
// count handshakes (including speculative fetches), not retired instructions.
module hybrid_profile(
    input logic clk, rst, active, i_join, i_under, d_restart, d_join, d_under,
                choose0, choose1
);
    int unsigned ij, ih, dr, dj, dh, local_predictions;
    always_ff @(posedge clk) begin
        if (rst) begin
            ij <= 0; ih <= 0; dr <= 0; dj <= 0; dh <= 0; local_predictions <= 0;
        end else if (active) begin
            if (i_join) ij <= ij+1;
            if (i_under) ih <= ih+1;
            if (d_restart) dr <= dr+1;
            if (d_join) dj <= dj+1;
            if (d_under) dh <= dh+1;
            local_predictions <= local_predictions + {31'd0,choose0} + {31'd0,choose1};
        end
    end
    final $display("i_join=%0d i_under=%0d d_restart=%0d d_join=%0d d_under=%0d local_predictions=%0d",
                   ij, ih, dr, dj, dh, local_predictions);
endmodule
bind exn_core hybrid_profile overlap(
    .clk, .rst, .active(counters.active),
    .i_join(u_icache.take_merge), .i_under(u_icache.take_under),
    .d_restart(u_dcache.restart), .d_join(u_dcache.merged),
    .d_under(u_dcache.tail && u_dcache.fast_hit),
    .choose0(live0 && live_fetch_out_inst[6:0] == 7'h63 && u_bpu.use_a),
    .choose1(live1 && live_fetch2_inst[6:0] == 7'h63 && u_bpu.use_b)
);
