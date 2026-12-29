module exn_csr (
`ifdef EXN_VECTOR
    input wire [4:0] vector_vl,
    input wire [31:0] vector_type,
    output reg [1:0] vector_round,
    input wire vector_sat,
    input wire vector_update,
    input wire [3:0] vector_restart,
    output reg [3:0] vector_start,
    output wire vector_enabled,
`endif
    input  wire        clk,
    input  wire        rst,
    input  wire [11:0] csr_addr,
    input  wire [31:0] csr_wdata,
    input  wire [1:0]  csr_op,
    input  wire        csr_we,
    input  wire        is_mret,
    input  wire        is_sret,
    input  wire [1:0]  retire_count,
    input  wire        sw_irq,
    input  wire        timer_irq,
    input  wire        ext_irq_m,
    input  wire        ext_irq_s,
    input  wire [63:0] mtime_in,
    input  wire        take_irq,
    input  wire        take_exception,
    input  wire [31:0] exception_cause,
    input  wire [31:0] exception_tval,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [31:0] epc,
    /* verilator lint_on UNUSEDSIGNAL */
    output reg  [31:0] csr_rdata,
    output wire        csr_valid,
    output wire [1:0]  priv_out,
    output wire [31:0] mepc_out,
    output wire [31:0] sepc_out,
    output wire [31:0] trap_target_out,
    output wire [31:0] trap_cause_out,
    output wire        irq_pending,
    output wire [31:0] satp_out,
    output wire        mstatus_mprv,
    output wire [1:0]  mstatus_mpp,
    output wire        mstatus_sum,
    output wire        mstatus_mxr,
    output wire        mstatus_tvm,
    output wire        mstatus_tw,
    output wire        mstatus_tsr
);
    localparam [1:0] PRIV_U = 2'b00,
                     PRIV_S = 2'b01,
                     PRIV_M = 2'b11;

`ifdef EXN_VECTOR
    localparam [31:0] VS_MASK = 32'h600;
`else
    localparam [31:0] VS_MASK = 0;
`endif
    localparam [31:0] MSTATUS_MASK = VS_MASK | 32'h007e_19aa; // TSR,TW,TVM,MXR,SUM,MPRV,MPP,SPP,MPIE,SPIE,MIE,SIE
    localparam [31:0] SSTATUS_MASK = VS_MASK | 32'h000c_0122; // MXR,SUM,SPP,SPIE,SIE
    localparam [31:0] MEDELEG_MASK = 32'h0000_b3ff; // exc 0..9, 12, 13, 15
    localparam [31:0] MIDELEG_MASK = 32'h0000_0222; // SEIP, STIP, SSIP
    localparam [31:0] MIE_MASK     = 32'h0000_0aaa; // MEIE,SEIE,MTIE,STIE,MSIE,SSIE

    reg [1:0]  priv;
    reg [31:0] mstatus, medeleg, mideleg, mie, mtvec, mcounteren;
    reg [31:0] mscratch, mepc, mcause, mtval;
    reg        mip_ssip, mip_stip, mip_seip;
    reg [31:0] pmpcfg0;
    reg [31:0] pmpaddr0, pmpaddr1, pmpaddr2, pmpaddr3;

    reg [31:0] stvec, scounteren, sscratch, sepc, scause, stval, satp;
    reg [63:0] mcycle, minstret;

    wire [31:0] mip_val = {20'b0,
                           ext_irq_m, 1'b0,
                           (mip_seip | ext_irq_s), 1'b0,
                           timer_irq, 1'b0,
                           mip_stip, 1'b0,
                           sw_irq, 1'b0,
                           mip_ssip, 1'b0};

    // Interrupt priority and delegation
    wire [31:0] m_irqs_raw = mip_val & mie & ~mideleg;
    wire [31:0] s_irqs_raw = mip_val & mie &  mideleg;
    wire        m_irq_en   = (priv != PRIV_M) || mstatus[3];
    wire        s_irq_en   = (priv == PRIV_U) || ((priv == PRIV_S) && mstatus[1]);
    wire [31:0] m_irqs     = m_irq_en ? m_irqs_raw : 32'b0;
    wire [31:0] s_irqs     = s_irq_en ? s_irqs_raw : 32'b0;

    wire        has_m_irq  = (m_irqs != 32'b0);
    wire        has_s_irq  = !has_m_irq && (s_irqs != 32'b0);
    assign      irq_pending = has_m_irq || has_s_irq;

    wire [3:0]  m_irq_code = m_irqs[11] ? 4'd11 :
                             m_irqs[3]  ? 4'd3  :
                             m_irqs[7]  ? 4'd7  :
                             m_irqs[9]  ? 4'd9  :
                             m_irqs[1]  ? 4'd1  : 4'd5;
    wire [3:0]  s_irq_code = s_irqs[9]  ? 4'd9  :
                             s_irqs[1]  ? 4'd1  : 4'd5;
    wire [3:0]  irq_code   = has_m_irq ? m_irq_code : s_irq_code;

    wire        exc_to_s   = (priv != PRIV_M) &&
                             (exception_cause[31:4] == 28'd0) &&
                             medeleg[{1'b0, exception_cause[3:0]}];
    wire        trap_to_s  = take_irq ? has_s_irq : exc_to_s;

    wire [31:0] tvec_base  = trap_to_s ? {stvec[31:2], 2'b00} : {mtvec[31:2], 2'b00};
    wire        tvec_vect  = (trap_to_s ? stvec[0] : mtvec[0]) && take_irq;
    assign trap_target_out = tvec_vect ? (tvec_base + {26'b0, irq_code, 2'b00}) : tvec_base;
    assign trap_cause_out  = take_irq  ? {1'b1, 27'b0, irq_code} : exception_cause;

    assign priv_out     = priv;
    assign mepc_out     = mepc;
    assign sepc_out     = sepc;
    assign satp_out     = satp;
    assign mstatus_mprv = mstatus[17];
    assign mstatus_mpp  = mstatus[12:11];
    assign mstatus_sum  = mstatus[18];
    assign mstatus_mxr  = mstatus[19];
    assign mstatus_tvm  = mstatus[20];
    assign mstatus_tw   = mstatus[21];
    assign mstatus_tsr  = mstatus[22];

    wire [31:0] csr_next = (csr_op == 2'b01) ? csr_wdata :
                           (csr_op == 2'b10) ? (csr_rdata | csr_wdata) :
                                               (csr_rdata & ~csr_wdata);

    // Privilege and counter-enable checks
    wire [1:0] csr_min_priv = csr_addr[9:8];
    wire       priv_ok      = (priv >= csr_min_priv);
    wire       tvm_block    = (priv == PRIV_S) && mstatus[20] && (csr_addr == 12'h180);
    wire       cy_ok        = (priv == PRIV_M) || (mcounteren[0] && ((priv == PRIV_S) || scounteren[0]));
    wire       tm_ok        = (priv == PRIV_M) || (mcounteren[1] && ((priv == PRIV_S) || scounteren[1]));
    wire       ir_ok        = (priv == PRIV_M) || (mcounteren[2] && ((priv == PRIV_S) || scounteren[2]));

`ifdef EXN_VECTOR
    reg sat_sticky;
    wire write_vcsr = csr_we && (csr_addr == 12'h008 || csr_addr == 12'h009 ||
                                csr_addr == 12'h00a || csr_addr == 12'h00f);
    always @(posedge clk) begin
        if (rst) begin
            sat_sticky <= 0;
            vector_round <= 0;
        end else if (vector_update) begin
            sat_sticky <= sat_sticky | vector_sat;
        end else if (write_vcsr) begin
            case (csr_addr)
                12'h009: sat_sticky <= csr_next[0];
                12'h00a: vector_round <= csr_next[1:0];
                12'h00f: {vector_round,sat_sticky} <= csr_next[2:0];
                default: ;
            endcase
        end
    end
    assign vector_enabled = |mstatus[10:9];
    wire [31:0] status_read = mstatus | {&mstatus[10:9],31'b0};
    always @(posedge clk) begin
        if (rst) vector_start <= 0;
        else if (vector_update) vector_start <= vector_restart;
        else if (csr_we && csr_addr == 12'h008) vector_start <= csr_next[3:0];
    end
`else
    wire [31:0] status_read = mstatus;
`endif
    reg csr_exists;
    always @(*) begin
        csr_exists = 1'b1;
        csr_rdata  = 32'b0;
        case (csr_addr)
`ifdef EXN_VECTOR
            12'h009: begin csr_rdata = {31'b0,sat_sticky}; csr_exists = vector_enabled; end
            12'h00a: begin csr_rdata = {30'b0,vector_round}; csr_exists = vector_enabled; end
            12'h00f: begin csr_rdata = {29'b0,vector_round,sat_sticky}; csr_exists = vector_enabled; end
            12'h008: begin csr_rdata = {28'b0,vector_start}; csr_exists = vector_enabled; end
            12'hc20: begin csr_rdata = {27'b0,vector_vl}; csr_exists = vector_enabled; end
            12'hc21: begin csr_rdata = vector_type; csr_exists = vector_enabled; end
            12'hc22: begin csr_rdata = 16; csr_exists = vector_enabled; end
`endif
            // Supervisor CSRs
            12'h100: csr_rdata = status_read & (SSTATUS_MASK | 32'h80000000);
            12'h104: csr_rdata = mie & mideleg;
            12'h105: csr_rdata = stvec;
            12'h106: csr_rdata = scounteren;
            12'h10a: csr_rdata = 32'b0; // senvcfg
            12'h140: csr_rdata = sscratch;
            12'h141: csr_rdata = sepc;
            12'h142: csr_rdata = scause;
            12'h143: csr_rdata = stval;
            12'h144: csr_rdata = mip_val & mideleg;
            12'h180: csr_rdata = satp;

            // Machine CSRs
            12'h300: csr_rdata = status_read;
            12'h301: csr_rdata = 32'h4014_1105; // RV32IMAC + S + U
            12'h302: csr_rdata = medeleg;
            12'h303: csr_rdata = mideleg;
            12'h304: csr_rdata = mie;
            12'h305: csr_rdata = mtvec;
            12'h306: csr_rdata = mcounteren;
            12'h30a: csr_rdata = 32'b0; // menvcfg
            12'h310: csr_rdata = 32'b0; // mstatush
            12'h31a: csr_rdata = 32'b0; // menvcfgh
            12'h320: csr_rdata = 32'b0; // mcountinhibit
            12'h340: csr_rdata = mscratch;
            12'h341: csr_rdata = mepc;
            12'h342: csr_rdata = mcause;
            12'h343: csr_rdata = mtval;
            12'h344: csr_rdata = mip_val;

            // PMP CSRs
            12'h3a0: csr_rdata = pmpcfg0;
            12'h3a1, 12'h3a2, 12'h3a3: csr_rdata = 32'b0;
            12'h3b0: csr_rdata = pmpaddr0;
            12'h3b1: csr_rdata = pmpaddr1;
            12'h3b2: csr_rdata = pmpaddr2;
            12'h3b3: csr_rdata = pmpaddr3;
            12'h3b4, 12'h3b5, 12'h3b6, 12'h3b7,
            12'h3b8, 12'h3b9, 12'h3ba, 12'h3bb,
            12'h3bc, 12'h3bd, 12'h3be, 12'h3bf: csr_rdata = 32'b0;

            // Machine performance counters & events
            12'hb00: csr_rdata = mcycle[31:0];
            12'hb80: csr_rdata = mcycle[63:32];
            12'hb02: csr_rdata = minstret[31:0];
            12'hb82: csr_rdata = minstret[63:32];

            // Unprivileged RO counters (gated by mcounteren/scounteren)
            12'hc00: begin csr_rdata = mcycle[31:0];    csr_exists = cy_ok; end
            12'hc80: begin csr_rdata = mcycle[63:32];   csr_exists = cy_ok; end
            12'hc01: begin csr_rdata = mtime_in[31:0];  csr_exists = tm_ok; end
            12'hc81: begin csr_rdata = mtime_in[63:32]; csr_exists = tm_ok; end
            12'hc02: begin csr_rdata = minstret[31:0];  csr_exists = ir_ok; end
            12'hc82: begin csr_rdata = minstret[63:32]; csr_exists = ir_ok; end

            // Machine info (RO)
            12'hf11, 12'hf12, 12'hf13, 12'hf14, 12'hf15: csr_rdata = 32'b0;

            default: begin
                // mhpmevent3..31 (0x323..0x33f), mhpmcounter3..31 (0xb03..0xb1f, 0xb83..0xb9f)
                if (((csr_addr >= 12'h323) && (csr_addr <= 12'h33f)) ||
                    ((csr_addr >= 12'hb03) && (csr_addr <= 12'hb1f)) ||
                    ((csr_addr >= 12'hb83) && (csr_addr <= 12'hb9f))) begin
                    csr_rdata  = 32'b0;
                    csr_exists = 1'b1;
                end else begin
                    csr_rdata  = 32'b0;
                    csr_exists = 1'b0;
                end
            end
        endcase
    end

    assign csr_valid = priv_ok && csr_exists && !tvm_block;

    // Legalize MPP writes: reserved 2'b10 maps to 2'b00 (U-mode).
    wire [1:0] next_mpp_raw = csr_next[12:11];
    wire [1:0] next_mpp     = (next_mpp_raw == 2'b10) ? PRIV_U : next_mpp_raw;

    always @(posedge clk) begin
        if (rst) begin
            priv       <= PRIV_M;
            mstatus    <= 32'h0000_1800; // MPP = M
            medeleg    <= 32'b0;
            mideleg    <= 32'b0;
            mie        <= 32'b0;
            mtvec      <= 32'b0;
            mcounteren <= 32'b0;
            mscratch   <= 32'b0;
            mepc       <= 32'b0;
            mcause     <= 32'b0;
            mtval      <= 32'b0;
            mip_ssip   <= 1'b0;
            mip_stip   <= 1'b0;
            mip_seip   <= 1'b0;
            pmpcfg0    <= 32'b0;
            pmpaddr0   <= 32'b0;
            pmpaddr1   <= 32'b0;
            pmpaddr2   <= 32'b0;
            pmpaddr3   <= 32'b0;
            stvec      <= 32'b0;
            scounteren <= 32'b0;
            sscratch   <= 32'b0;
            sepc       <= 32'b0;
            scause     <= 32'b0;
            stval      <= 32'b0;
            satp       <= 32'b0;
            mcycle     <= 64'b0;
            minstret   <= 64'b0;
        end else begin
            mcycle <= mcycle + 64'd1;
            if (|retire_count)
                minstret <= minstret + {62'd0, retire_count};

`ifdef EXN_VECTOR
            if (vector_update || write_vcsr) mstatus[10:9] <= 3;
`endif
            if (take_exception || take_irq) begin
                if (trap_to_s) begin
                    sepc        <= {epc[31:1], 1'b0};
                    scause      <= trap_cause_out;
                    stval       <= take_exception ? exception_tval : 32'b0;
                    mstatus[5]  <= mstatus[1]; // SPIE <= SIE
                    mstatus[1]  <= 1'b0;       // SIE  <= 0
                    mstatus[8]  <= priv[0];    // SPP  <= priv[0]
                    priv        <= PRIV_S;
                end else begin
                    mepc           <= {epc[31:1], 1'b0};
                    mcause         <= trap_cause_out;
                    mtval          <= take_exception ? exception_tval : 32'b0;
                    mstatus[7]     <= mstatus[3]; // MPIE <= MIE
                    mstatus[3]     <= 1'b0;       // MIE  <= 0
                    mstatus[12:11] <= priv;       // MPP  <= priv
                    priv           <= PRIV_M;
                end
            end else if (is_mret) begin
                priv           <= (mstatus[12:11] == 2'b10) ? PRIV_U : mstatus[12:11];
                mstatus[3]     <= mstatus[7]; // MIE  <= MPIE
                mstatus[7]     <= 1'b1;       // MPIE <= 1
                mstatus[12:11] <= PRIV_U;     // MPP  <= U
                if (mstatus[12:11] != PRIV_M)
                    mstatus[17] <= 1'b0;      // Clear MPRV when leaving M-mode
            end else if (is_sret) begin
                priv        <= mstatus[8] ? PRIV_S : PRIV_U;
                mstatus[1]  <= mstatus[5]; // SIE  <= SPIE
                mstatus[5]  <= 1'b1;       // SPIE <= 1
                mstatus[8]  <= 1'b0;       // SPP  <= U
                mstatus[17] <= 1'b0;       // Clear MPRV on SRET
            end else if (csr_we && (csr_op != 2'b00)) begin
                case (csr_addr)
                    // Supervisor CSRs
                    12'h100: mstatus    <= (mstatus & ~SSTATUS_MASK) | (csr_next & SSTATUS_MASK);
                    12'h104: mie        <= (mie & ~mideleg) | (csr_next & mideleg & MIE_MASK);
                    12'h105: stvec      <= {csr_next[31:2], 1'b0, csr_next[0]};
                    12'h106: scounteren <= csr_next & 32'h0000_0007;
                    12'h140: sscratch   <= csr_next;
                    12'h141: sepc       <= {csr_next[31:1], 1'b0};
                    12'h142: scause     <= csr_next;
                    12'h143: stval      <= csr_next;
                    12'h144: if (mideleg[1]) mip_ssip <= csr_next[1];
                    12'h180: satp       <= {csr_next[31], 9'b0, csr_next[21:0]};

                    // Machine CSRs
                    12'h300: mstatus    <= ((csr_next & MSTATUS_MASK) & ~32'h0000_1800) |
                                           {19'b0, next_mpp, 11'b0};
                    12'h302: medeleg    <= csr_next & MEDELEG_MASK;
                    12'h303: mideleg    <= csr_next & MIDELEG_MASK;
                    12'h304: mie        <= csr_next & MIE_MASK;
                    12'h305: mtvec      <= {csr_next[31:2], 1'b0, csr_next[0]};
                    12'h306: mcounteren <= csr_next & 32'h0000_0007;
                    12'h340: mscratch   <= csr_next;
                    12'h341: mepc       <= {csr_next[31:1], 1'b0};
                    12'h342: mcause     <= csr_next;
                    12'h343: mtval      <= csr_next;
                    12'h344: begin
                        mip_ssip <= csr_next[1];
                        mip_stip <= csr_next[5];
                        // SEIP reads include the PLIC line. CSRRS/CSRRC must
                        // modify only the software bit, never latch the line.
                        mip_seip <= (csr_op == 2'b01) ? csr_wdata[9] :
                                    (csr_op == 2'b10) ? mip_seip | csr_wdata[9] :
                                                       mip_seip & ~csr_wdata[9];
                    end
                    12'h3a0: pmpcfg0    <= csr_next;
                    12'h3b0: pmpaddr0   <= csr_next;
                    12'h3b1: pmpaddr1   <= csr_next;
                    12'h3b2: pmpaddr2   <= csr_next;
                    12'h3b3: pmpaddr3   <= csr_next;
                    12'hb00: mcycle[31:0]    <= csr_next;
                    12'hb80: mcycle[63:32]   <= csr_next;
                    12'hb02: minstret[31:0]  <= csr_next;
                    12'hb82: minstret[63:32] <= csr_next;
                    default: ;
                endcase
            end
        end
    end
endmodule
