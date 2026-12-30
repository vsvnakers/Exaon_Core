// Bare-machine profile. All CSR operations are serialized at the ROB head.
module x1_csr import x1_pkg::*; (
    input logic clk,rst,
    input logic [3:0] commits,
    input decode_t u,
    input word_t src,tval,
    input logic [3:0] fault,
    input logic irq,enable_irq,
    input word_t timer,
    input logic fp_dirty,
    input logic [4:0] fp_flags,
    output logic fp_enable,
    output logic [2:0] frm,
    output logic take_irq,
    output logic [3:0] exception,
    output word_t value,trap_pc
);
    word_t cycles,instret,mtvec,mepc,mcause,mtval,scratch;
    logic mie,mpie,meie;
`ifdef EXN_RV64_FD
    logic [1:0] fs;
    logic [4:0] flags;
    assign fp_enable=|fs;
    localparam word_t FD=64'h28;
    wire word_t fp_status={&fs,48'b0,fs,13'b0};
`else
    assign fp_enable=0;
    assign frm=0;
    localparam word_t FD=0,fp_status=0;
`endif
    wire [11:0] id=u.ins[31:20];
    wire [2:0] f=u.ins[14:12];
    wire system_op=u.ins[6:0]==7'h73;
    wire mret=u.ins==32'h30200073;
    wire write=system_op && f[1:0]!=0 && (f[1:0]==1 || u.ins[19:15]!=0);
    wire [63:0] operand=f[2] ? word_t'(u.ins[19:15]) : src;
    wire [63:0] result=f[1:0]==1 ? operand : f[0] ? value & ~operand : value | operand;
    logic valid;
    always_comb begin
        valid=1;
        case(id)
`ifdef EXN_RV64_FD
            12'h001: begin value=word_t'(flags); valid=fp_enable; end
            12'h002: begin value=word_t'(frm); valid=fp_enable; end
            12'h003: begin value=word_t'({frm,flags}); valid=fp_enable; end
`endif
            12'h300: value=fp_status | 64'h1800 | (word_t'(mie)<<3) | (word_t'(mpie)<<7);
`ifdef EXN_RV64_NO_B
            12'h301: value=64'h8000000000001105 | FD;
`else
            12'h301: value=64'h8000000000001107 | FD;
`endif
            12'h304: value=word_t'(meie)<<11;
            12'h305: value=mtvec;
            12'h340: value=scratch;
            12'h341: value=mepc;
            12'h342: value=mcause;
            12'h343: value=mtval;
            12'h344: value=word_t'(irq)<<11;
            12'hb00,12'hc00: value=cycles;
            12'hc01: value=timer;
            12'hb02,12'hc02: value=instret;
            12'hf14: value=0;
            default: begin valid=0; value=0; end
        endcase
        exception=fault;
        if(system_op && fault==0) begin
            if(u.ins==32'h73) exception=11;
            else if(u.ins==32'h100073) exception=3;
            else if(!mret && u.ins!=32'h10500073 &&
                (!valid || f[1:0]==0 || (write && id[11:10]==3))) exception=2;
        end
        take_irq=mie && meie && irq && enable_irq && exception==0;
        trap_pc=mret && !take_irq && exception==0 ? mepc : mtvec;
    end
    // 'fault' and interrupt are qualified with an actual head operation.
    always_ff @(posedge clk) begin
        if(rst) begin
`ifdef EXN_RV64_FD
            fs<=0; frm<=0; flags<=0;
`endif
            cycles<=0; instret<=0; mtvec<=0; mepc<=0; mcause<=0; mtval<=0;
            scratch<=0; mie<=0; mpie<=0; meie<=0;
        end else begin
`ifdef EXN_RV64_FD
            if(fp_dirty) begin fs<=3; flags<=flags | fp_flags; end
`endif
            cycles<=cycles+1'b1; instret<=instret+word_t'(commits);
            if(exception!=0 || take_irq) begin
                mepc<=u.pc; mpie<=mie; mie<=0;
                mcause<=take_irq ? 64'h800000000000000b : word_t'(exception);
                mtval<=take_irq ? 0 : exception==2 ? word_t'(u.ins) : tval;
            end else if(commits!=0 && system_op) begin
                if(mret) begin mie<=mpie; mpie<=1; end
                if(write) case(id)
`ifdef EXN_RV64_FD
                    12'h001: begin flags<=result[4:0]; fs<=3; end
                    12'h002: begin frm<=result[2:0]; fs<=3; end
                    12'h003: begin flags<=result[4:0]; frm<=result[7:5]; fs<=3; end
`endif
                    12'h300: begin
                        mie<=result[3]; mpie<=result[7];
`ifdef EXN_RV64_FD
                        fs<=result[14:13];
`endif
                    end
                    12'h304: meie<=result[11];
                    12'h305: mtvec<={result[63:2],2'b0};
                    12'h340: scratch<=result;
                    12'h341: mepc<={result[63:1],1'b0};
                    12'h342: mcause<=result;
                    12'h343: mtval<=result;
                    12'hb00: cycles<=result;
                    12'hb02: instret<=result;
                    default: ;
                endcase
            end
        end
    end
endmodule
