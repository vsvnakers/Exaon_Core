module exn_mmu #(
    parameter TLB_ENTRIES = 16
)(
    input         clk,
    input         rst,

    // CSR / Privilege control
    input  [1:0]  cur_priv,
    /* verilator lint_off UNUSEDSIGNAL */
    input  [31:0] satp,
    /* verilator lint_on UNUSEDSIGNAL */
    input         mstatus_mprv,
    input  [1:0]  mstatus_mpp,
    input         mstatus_sum,
    input         mstatus_mxr,
    input         flush_tlb,

    // IFU virtual interface (from exn_ifetch)
    input         if_req_valid,
    output        if_req_ready,
    input  [31:0] if_va,
    output        if_resp_valid,
    input         if_resp_ready,
    output [31:0] if_rdata,
    output [1:0]  if_resp_err,     // 00=ok, 01=page_fault, 10=bus_err

    // IFU physical interface (to exn_icache)
    output        ic_req_valid,
    input         ic_req_ready,
    output [31:0] ic_pa,
    input         ic_resp_valid,
    output        ic_resp_ready,
    input  [31:0] ic_rdata,
    input  [1:0]  ic_resp,

    // LSU virtual interface (from exn_core MEM stage)
    input         lsu_req_valid,
    output        lsu_req_ready,
    input         lsu_write,
    input         lsu_is_amo,
    input         lsu_busy_mem,    // MEM stage has active dcache transaction (MEM_WAIT/AMO)
    input  [31:0] lsu_va,
    input  [2:0]  lsu_size,
    input  [31:0] lsu_wdata,
    input  [3:0]  lsu_wstrb,
    output        lsu_resp_valid,
    output [31:0] lsu_rdata,
    output [1:0]  lsu_resp,
    output        lsu_page_fault,
    input         lsu_fault_ack,

    // D-Cache physical port (shared between LSU and coherent Hardware PTW)
    output        dc_req_valid,
    output        dc_from_lsu,
    input         dc_req_ready,
    output        dc_write,
    output [31:0] dc_pa,
    output [2:0]  dc_size,
    output [31:0] dc_wdata,
    output [3:0]  dc_wstrb,
    input         dc_resp_valid,
    input  [31:0] dc_rdata,
    input  [1:0]  dc_resp
);
    localparam [1:0] PRIV_U = 2'b00,
                     PRIV_M = 2'b11;

    localparam [1:0] ACC_FETCH = 2'd0,
                     ACC_LOAD  = 2'd1,
                     ACC_STORE = 2'd2,
                     ACC_AMO   = 2'd3;

    localparam [2:0] PTW_IDLE  = 3'd0,
                     PTW_REQ   = 3'd1,
                     PTW_WAIT  = 3'd2,
                     PTW_CHECK = 3'd3;

    // ------------------------------------------------------------------
    // ITLB & DTLB storage (16-entry fully associative, round-robin)
    // ------------------------------------------------------------------
    reg [TLB_ENTRIES-1:0] itlb_valid, dtlb_valid;
    reg [TLB_ENTRIES-1:0] itlb_super, dtlb_super;
    reg [19:0] itlb_vpn  [0:TLB_ENTRIES-1];
    reg [19:0] itlb_ppn  [0:TLB_ENTRIES-1];
    reg [5:0]  itlb_perm [0:TLB_ENTRIES-1]; // {D,A,U,X,W,R}
    reg [19:0] dtlb_vpn  [0:TLB_ENTRIES-1];
    reg [19:0] dtlb_ppn  [0:TLB_ENTRIES-1];
    reg [5:0]  dtlb_perm [0:TLB_ENTRIES-1];
    reg [3:0]  itlb_rr, dtlb_rr;

    // PTW state
    reg [2:0]  ptw_state;
    reg        ptw_for_lsu;
    reg        ptw_level;          // 1 = root (4MB), 0 = leaf (4KB)
    reg [19:0] ptw_vpn;
    reg [1:0]  ptw_acc;
    reg [1:0]  ptw_priv;
    reg [31:0] ptw_pte_addr;
    /* verilator lint_off UNUSEDSIGNAL */
    reg [31:0] ptw_pte;
    /* verilator lint_on UNUSEDSIGNAL */
    reg        ptw_bus_err;

    reg        if_pf_valid;
    reg        if_pf_latched;
    reg [19:0] if_pf_vpn;
    reg        lsu_pf_latched;

    // Effective privilege and MMU enable
    wire       if_mmu_en    = satp[31] && (cur_priv != PRIV_M);
    wire [1:0] lsu_eff_priv = ((cur_priv == PRIV_M) && mstatus_mprv) ? mstatus_mpp : cur_priv;
    wire       lsu_mmu_en   = satp[31] && (lsu_eff_priv != PRIV_M);
    wire [1:0] lsu_acc      = lsu_is_amo ? ACC_AMO : (lsu_write ? ACC_STORE : ACC_LOAD);

    function automatic check_perm(
        input [5:0] perm, // {D, A, U, X, W, R}
        input [1:0] acc,
        input [1:0] eff_priv,
        input       sum,
        input       mxr
    );
        reg r_bit, w_bit, x_bit, u_bit, a_bit, d_bit;
        reg priv_ok, rwx_ok;
        begin
            r_bit = perm[0];
            w_bit = perm[1];
            x_bit = perm[2];
            u_bit = perm[3];
            a_bit = perm[4];
            d_bit = perm[5];

            if (acc == ACC_FETCH) begin
                priv_ok = (eff_priv == PRIV_U) ? u_bit : !u_bit;
                rwx_ok  = x_bit && a_bit;
            end else if (acc == ACC_LOAD) begin
                priv_ok = (eff_priv == PRIV_U) ? u_bit : (!u_bit || sum);
                rwx_ok  = (r_bit || (mxr && x_bit)) && a_bit;
            end else if (acc == ACC_STORE) begin
                priv_ok = (eff_priv == PRIV_U) ? u_bit : (!u_bit || sum);
                rwx_ok  = w_bit && a_bit && d_bit;
            end else begin // ACC_AMO requires R, W, A, D
                priv_ok = (eff_priv == PRIV_U) ? u_bit : (!u_bit || sum);
                rwx_ok  = r_bit && w_bit && a_bit && d_bit;
            end
            check_perm = priv_ok && rwx_ok;
        end
    endfunction

    // ------------------------------------------------------------------
    // Combinational ITLB lookup
    // ------------------------------------------------------------------
    reg        itlb_hit;
    reg [19:0] itlb_hit_ppn;
    reg        itlb_hit_super;
    reg [5:0]  itlb_hit_perm;
    integer ii;
    always @(*) begin
        itlb_hit       = 1'b0;
        itlb_hit_ppn   = 20'b0;
        itlb_hit_super = 1'b0;
        itlb_hit_perm  = 6'b0;
        for (ii = 0; ii < TLB_ENTRIES; ii = ii + 1) begin
            if (itlb_valid[ii] &&
                (itlb_vpn[ii][19:10] == if_va[31:22]) &&
                (itlb_super[ii] || (itlb_vpn[ii][9:0] == if_va[21:12]))) begin
                itlb_hit       = 1'b1;
                itlb_hit_ppn   = itlb_ppn[ii];
                itlb_hit_super = itlb_super[ii];
                itlb_hit_perm  = itlb_perm[ii];
            end
        end
    end

    wire       if_perm_ok = check_perm(itlb_hit_perm, ACC_FETCH, cur_priv, mstatus_sum, mstatus_mxr);
    wire [31:0] if_pa_xlate = {itlb_hit_ppn[19:10],
                               itlb_hit_super ? if_va[21:12] : itlb_hit_ppn[9:0],
                               if_va[11:0]};

    // ------------------------------------------------------------------
    // Combinational DTLB lookup
    // ------------------------------------------------------------------
    reg        dtlb_hit;
    reg [19:0] dtlb_hit_ppn;
    reg        dtlb_hit_super;
    reg [5:0]  dtlb_hit_perm;
    integer di;
    always @(*) begin
        dtlb_hit       = 1'b0;
        dtlb_hit_ppn   = 20'b0;
        dtlb_hit_super = 1'b0;
        dtlb_hit_perm  = 6'b0;
        for (di = 0; di < TLB_ENTRIES; di = di + 1) begin
            if (dtlb_valid[di] &&
                (dtlb_vpn[di][19:10] == lsu_va[31:22]) &&
                (dtlb_super[di] || (dtlb_vpn[di][9:0] == lsu_va[21:12]))) begin
                dtlb_hit       = 1'b1;
                dtlb_hit_ppn   = dtlb_ppn[di];
                dtlb_hit_super = dtlb_super[di];
                dtlb_hit_perm  = dtlb_perm[di];
            end
        end
    end

    wire        lsu_perm_ok  = check_perm(dtlb_hit_perm, lsu_acc, lsu_eff_priv, mstatus_sum, mstatus_mxr);
    wire [31:0] lsu_pa_xlate = {dtlb_hit_ppn[19:10],
                                dtlb_hit_super ? lsu_va[21:12] : dtlb_hit_ppn[9:0],
                                lsu_va[11:0]};

    wire lsu_tlb_pf   = lsu_req_valid && lsu_mmu_en && dtlb_hit && !lsu_perm_ok;
    wire lsu_need_ptw = lsu_req_valid && lsu_mmu_en && !dtlb_hit && !lsu_pf_latched;
    wire if_pf_hit    = if_req_valid  && if_mmu_en  && if_pf_latched && (if_va[31:12] == if_pf_vpn);
    wire if_tlb_pf    = if_req_valid  && if_mmu_en  && itlb_hit && !if_perm_ok && !if_pf_valid;
    wire if_pf_accept = (if_tlb_pf || if_pf_hit) && !if_pf_valid;
    wire if_need_ptw  = if_req_valid  && if_mmu_en  && !itlb_hit && !if_pf_valid && !if_pf_hit;

    // ------------------------------------------------------------------
    // IFU -> I-Cache multiplexing
    // ------------------------------------------------------------------
    wire if_go_icache = if_req_valid && !if_pf_valid && !if_pf_hit &&
                        (!if_mmu_en || (itlb_hit && if_perm_ok));
    assign ic_req_valid  = if_go_icache;
    assign ic_pa         = if_mmu_en ? if_pa_xlate : if_va;
    assign if_req_ready  = if_pf_valid  ? 1'b0 :
                           if_pf_accept ? 1'b1 :
                           if_go_icache ? ic_req_ready : 1'b0;
    assign if_resp_valid = if_pf_valid || ic_resp_valid;
    assign ic_resp_ready = !if_pf_valid && if_resp_ready;
    assign if_rdata      = ic_rdata;
    assign if_resp_err   = if_pf_valid ? 2'b01 : ((ic_resp != 2'b00) ? 2'b10 : 2'b00);

    // ------------------------------------------------------------------
    // LSU / PTW -> D-Cache multiplexing
    // ------------------------------------------------------------------
    wire ptw_owns_dc  = (ptw_state == PTW_REQ) || (ptw_state == PTW_WAIT);
    wire lsu_go_dc    = lsu_req_valid && !ptw_owns_dc && !lsu_pf_latched &&
                        (!lsu_mmu_en || (dtlb_hit && lsu_perm_ok));

    assign dc_from_lsu   = lsu_go_dc;
    assign dc_req_valid  = (ptw_state == PTW_REQ) ? 1'b1 : lsu_go_dc;
    assign dc_write      = (ptw_state == PTW_REQ) ? 1'b0 : lsu_write;
    assign dc_pa         = (ptw_state == PTW_REQ) ? ptw_pte_addr : (lsu_mmu_en ? lsu_pa_xlate : lsu_va);
    assign dc_size       = (ptw_state == PTW_REQ) ? 3'd2 : lsu_size;
    assign dc_wdata      = lsu_wdata;
    assign dc_wstrb      = lsu_wstrb;

    assign lsu_req_ready  = lsu_go_dc && dc_req_ready;
    assign lsu_resp_valid = !ptw_owns_dc && dc_resp_valid;
    assign lsu_rdata      = dc_rdata;
    assign lsu_resp       = dc_resp;
    assign lsu_page_fault = lsu_pf_latched || lsu_tlb_pf;

    // ------------------------------------------------------------------
    // PTW PTE check wires
    // ------------------------------------------------------------------
    wire pte_v       = ptw_pte[0];
    wire pte_r       = ptw_pte[1];
    wire pte_w       = ptw_pte[2];
    wire pte_x       = ptw_pte[3];
    wire pte_is_leaf = pte_r || pte_x;
    wire pte_pa_oob  = (ptw_pte[31:30] != 2'b00);
    wire pte_bad_sup = ptw_level && (ptw_pte[19:10] != 10'd0);
    wire pte_invalid = ptw_bus_err || !pte_v || (!pte_r && pte_w) || pte_pa_oob;
    wire [5:0] pte_perm_bits = {ptw_pte[7:6], ptw_pte[4:1]};
    wire pte_perm_ok = check_perm(pte_perm_bits, ptw_acc, ptw_priv, mstatus_sum, mstatus_mxr);

    always @(posedge clk) begin
        if (rst) begin
            itlb_valid     <= {TLB_ENTRIES{1'b0}};
            dtlb_valid     <= {TLB_ENTRIES{1'b0}};
            itlb_super     <= {TLB_ENTRIES{1'b0}};
            dtlb_super     <= {TLB_ENTRIES{1'b0}};
            itlb_rr        <= 4'd0;
            dtlb_rr        <= 4'd0;
            ptw_state      <= PTW_IDLE;
            ptw_for_lsu    <= 1'b0;
            ptw_level      <= 1'b1;
            ptw_vpn        <= 20'b0;
            ptw_acc        <= ACC_FETCH;
            ptw_priv       <= PRIV_M;
            ptw_pte_addr   <= 32'b0;
            ptw_pte        <= 32'b0;
            ptw_bus_err    <= 1'b0;
            if_pf_valid    <= 1'b0;
            if_pf_latched  <= 1'b0;
            if_pf_vpn      <= 20'b0;
            lsu_pf_latched <= 1'b0;
        end else begin
            if (if_pf_valid && if_resp_ready)
                if_pf_valid <= 1'b0;
            else if (if_pf_accept)
                if_pf_valid <= 1'b1;

            if (if_pf_latched && (if_pf_accept || !if_req_valid || (if_va[31:12] != if_pf_vpn)))
                if_pf_latched <= 1'b0;

            if (lsu_fault_ack)
                lsu_pf_latched <= 1'b0;

            if (flush_tlb) begin
                itlb_valid <= {TLB_ENTRIES{1'b0}};
                dtlb_valid <= {TLB_ENTRIES{1'b0}};
            end

            case (ptw_state)
                PTW_IDLE: begin
                    if (lsu_need_ptw && !lsu_busy_mem) begin
                        ptw_for_lsu  <= 1'b1;
                        ptw_level    <= 1'b1;
                        ptw_vpn      <= lsu_va[31:12];
                        ptw_acc      <= lsu_acc;
                        ptw_priv     <= lsu_eff_priv;
                        ptw_pte_addr <= {satp[19:0], lsu_va[31:22], 2'b00};
                        ptw_state    <= PTW_REQ;
                    end else if (if_need_ptw && !lsu_req_valid && !lsu_busy_mem) begin
                        ptw_for_lsu  <= 1'b0;
                        ptw_level    <= 1'b1;
                        ptw_vpn      <= if_va[31:12];
                        ptw_acc      <= ACC_FETCH;
                        ptw_priv     <= cur_priv;
                        ptw_pte_addr <= {satp[19:0], if_va[31:22], 2'b00};
                        ptw_state    <= PTW_REQ;
                    end
                end

                PTW_REQ: begin
                    if (dc_req_ready) begin
                        if (dc_resp_valid) begin
                            ptw_pte     <= dc_rdata;
                            ptw_bus_err <= (dc_resp != 2'b00);
                            ptw_state   <= PTW_CHECK;
                        end else begin
                            ptw_state   <= PTW_WAIT;
                        end
                    end
                end

                PTW_WAIT: begin
                    if (dc_resp_valid) begin
                        ptw_pte     <= dc_rdata;
                        ptw_bus_err <= (dc_resp != 2'b00);
                        ptw_state   <= PTW_CHECK;
                    end
                end

                PTW_CHECK: begin
                    if (pte_invalid) begin
                        if (ptw_for_lsu) begin
                            lsu_pf_latched <= 1'b1;
                        end else if (if_req_valid && (if_va[31:12] == ptw_vpn)) begin
                            if_pf_latched <= 1'b1;
                            if_pf_vpn     <= ptw_vpn;
                        end
                        ptw_state <= PTW_IDLE;
                    end else if (pte_is_leaf) begin
                        if (pte_bad_sup || !pte_perm_ok) begin
                            if (ptw_for_lsu) begin
                                lsu_pf_latched <= 1'b1;
                            end else if (if_req_valid && (if_va[31:12] == ptw_vpn)) begin
                                if_pf_latched <= 1'b1;
                                if_pf_vpn     <= ptw_vpn;
                            end
                        end else begin
                            if (ptw_for_lsu) begin
                                dtlb_valid[dtlb_rr] <= 1'b1;
                                dtlb_super[dtlb_rr] <= ptw_level;
                                dtlb_vpn[dtlb_rr]   <= ptw_vpn;
                                dtlb_ppn[dtlb_rr]   <= ptw_pte[29:10];
                                dtlb_perm[dtlb_rr]  <= pte_perm_bits;
                                dtlb_rr             <= dtlb_rr + 4'd1;
                            end else begin
                                itlb_valid[itlb_rr] <= 1'b1;
                                itlb_super[itlb_rr] <= ptw_level;
                                itlb_vpn[itlb_rr]   <= ptw_vpn;
                                itlb_ppn[itlb_rr]   <= ptw_pte[29:10];
                                itlb_perm[itlb_rr]  <= pte_perm_bits;
                                itlb_rr             <= itlb_rr + 4'd1;
                            end
                        end
                        ptw_state <= PTW_IDLE;
                    end else begin
                        // Non-leaf pointer PTE
                        if (!ptw_level) begin
                            if (ptw_for_lsu) begin
                                lsu_pf_latched <= 1'b1;
                            end else if (if_req_valid && (if_va[31:12] == ptw_vpn)) begin
                                if_pf_latched <= 1'b1;
                                if_pf_vpn     <= ptw_vpn;
                            end
                            ptw_state <= PTW_IDLE;
                        end else begin
                            ptw_level    <= 1'b0;
                            ptw_pte_addr <= {ptw_pte[29:10], ptw_vpn[9:0], 2'b00};
                            ptw_state    <= PTW_REQ;
                        end
                    end
                end

                default: ptw_state <= PTW_IDLE;
            endcase
        end
    end
endmodule
