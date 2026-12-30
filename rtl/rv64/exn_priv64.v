// Single hart M/S/U state. Unsupported CSRs trap (OpenSBI probes these).
module exn_priv64 #(parameter ENABLED=1)(
    input clk,rst,fire,
    input [63:0] pc,
    input [31:0] inst,
    input [63:0] a,
    input [3:0] fault,
    input [63:0] fault_addr,timer,
    input mtip,msip,meip,seip,
    input [3:0] retire_count,
    input inhibit_irq,
    output interrupt,
    input [63:12] page,
    input machine,execute,store,
    output allow,locked,
`ifdef EXN_RV64_FD
    input fp_dirty,
    input [4:0] fp_flags,
    output reg [2:0] frm,
`endif
    output reg [1:0] priv,
    output reg [63:0] satp,status,
    output trap,
    output [3:0] trap_cause,
    output [63:0] target,
    output redirect,
    output reg [63:0] value
);
`ifdef EXN_RV64_FD
    reg [4:0] flags;
    localparam [63:0] FS=64'h6000, FD=64'h28;
`else
    localparam [63:0] FS=0, FD=0;
`endif
`ifdef EXN_RV64_NO_B
    localparam [63:0] B_EXT=0;
`else
    localparam [63:0] B_EXT=2;
`endif
    localparam [63:0] S_MASK=64'hc0122 | FS, M_MASK=64'h7e19aa | FS;
    wire [63:0] summary={&status[14:13],63'b0};
    reg [63:0] mtvec,stvec,mepc,sepc,mcause,scause,mtval,stval,mscratch,sscratch;
    reg [63:0] medeleg,mideleg,mie,pending,cycles,retired,mcounteren,scounteren;
    wire [63:0] mip=pending | {52'b0,meip,1'b0,seip,1'b0,mtip,3'b0,msip,3'b0};
    wire [11:0] num=inst[31:20];
    wire [2:0] f=inst[14:12];
    wire sys=inst[6:0]==7'h73;
    wire csr=sys && |f[1:0];
    wire write=csr && (f[1:0]==1 || inst[19:15]!=0);
    wire [63:0] src=f[2] ? {59'b0,inst[19:15]} : a;
    wire [63:0] data=f[1:0]==1 ? src : f[0] ? value & ~src : value | src;
    wire pmp_known;
    wire [63:0] pmp_value;
    exn_pmp64 pmp(clk,rst,fire && ENABLED && write && !trap,num,data,
                  pmp_known,pmp_value,page,machine,execute,store,allow,locked);
    reg known;
    always @* begin
        known=1;
        case(num)
`ifdef EXN_RV64_FD
            12'h001: begin value={59'b0,flags}; known=|status[14:13]; end
            12'h002: begin value={61'b0,frm}; known=|status[14:13]; end
            12'h003: begin value={56'b0,frm,flags}; known=|status[14:13]; end
`endif
            12'h100: value=summary | (status & (S_MASK | 64'h300000000));
            12'h104: value=mie & mideleg;
            12'h105: value=stvec;
            12'h106: value=scounteren;
            12'h140: value=sscratch;
            12'h141: value=sepc;
            12'h142: value=scause;
            12'h143: value=stval;
            12'h144: value=mip & mideleg;
            12'h180: value=satp;
            12'h300: value=summary | status;
            12'h301: value=64'h8000000000141105 | B_EXT | FD; // RV64IMACBSU plus optional F/D
            12'h302: value=medeleg;
            12'h303: value=mideleg;
            12'h304: value=mie;
            12'h305: value=mtvec;
            12'h306: value=mcounteren;
            12'h340: value=mscratch;
            12'h341: value=mepc;
            12'h342: value=mcause;
            12'h343: value=mtval;
            12'h344: value=mip;
            12'hb00,12'hc00: value=cycles;
            12'hc01: value=timer;
            12'hb02,12'hc02: value=retired;
            12'h30a,12'h10a,12'hf11,12'hf12,12'hf13,12'hf14,12'hf15: value=0;
            default: begin
                // Unimplemented hardware performance events are read-only zero WARL fields.
                known=pmp_known || ((num[11:5]==7'h19 || num[11:5]==7'h58) && num[4:0]>=3);
                value=pmp_known ? pmp_value : 0;
            end
        endcase
    end
    wire ecall=inst==32'h73,brk=inst==32'h100073;
    wire mret=inst==32'h30200073 && priv==3;
    wire sret=inst==32'h10200073 && priv!=0 && !(priv==1 && status[22]);
    wire sfence=sys && f==0 && inst[31:25]==9 && inst[11:7]==0 && priv!=0 && !(priv==1 && status[20]);
    wire wfi=inst==32'h10500073 && priv!=0 && !(priv==1 && status[21]);
    wire denied=(num==12'h180 && priv==1 && status[20]) ||
        (num[11:5]==7'h60 && priv!=3 && (!mcounteren[{1'b0,num[4:0]}] || (priv==0 && !scounteren[{1'b0,num[4:0]}])));
    wire illegal=sys && !(mret || sret || sfence || wfi || ecall || brk ||
        (csr && known && !denied && priv>=num[9:8] && !(write && num[11:10]==3)));
    wire [63:0] eligible=mip & mie & ((priv!=3 || status[3] ? ~mideleg : 0) |
        (priv==0 || (priv==1 && status[1]) ? mideleg : 0));
    wire irq=ENABLED && |eligible && fault==0 && !inhibit_irq;
    assign interrupt=irq;
    wire [3:0] irq_num=eligible[11]?11:eligible[3]?3:eligible[7]?7:eligible[9]?9:eligible[1]?1:5;
    assign trap_cause=irq ? irq_num : fault!=0 ? fault : brk ? 3 : ecall ? 8+{2'b0,priv} : 2;
    assign trap=irq || fault!=0 || illegal || brk || ecall || (!ENABLED && sys);
    wire to_s=priv!=3 && (irq ? mideleg[{2'b0,trap_cause}] : medeleg[{2'b0,trap_cause}]);
    wire [63:0] vector=to_s ? stvec : mtvec;
    assign redirect=mret || sret;
    assign target=trap ? {vector[63:2],2'b0}+(irq && vector[1:0]==1 ? {58'b0,trap_cause,2'b0} : 0) :
                         mret ? mepc : sepc;
    wire [63:0] tval=irq ? 0 : trap_cause==2 ? {32'b0,inst} : brk ? pc : fault!=0 ? fault_addr : 0;
    always @(posedge clk) begin
        if(rst) begin
`ifdef EXN_RV64_FD
            frm<=0; flags<=0;
`endif
            priv<=3; status<=64'ha00000000; satp<=0;
            medeleg<=0; mideleg<=0; mie<=0; pending<=0; mtvec<=0; stvec<=0;
            cycles<=0; retired<=0; mcounteren<=0; scounteren<=0;
            mepc<=0; sepc<=0; mcause<=0; scause<=0; mtval<=0; stval<=0;
            mscratch<=0; sscratch<=0;
        end else begin
`ifdef EXN_RV64_FD
            if(fp_dirty) begin
                status[14:13]<=3;
                flags<=flags | fp_flags;
            end
`endif
            cycles<=cycles+1;
            retired<=retired+{60'b0,retire_count};
            if(fire && ENABLED) begin
                if(trap) begin
                    if(to_s) begin
                        sepc<=pc; scause<={irq,59'b0,trap_cause}; stval<=tval;
                        status[8]<=priv[0]; status[5]<=status[1]; status[1]<=0; priv<=1;
                    end else begin
                        mepc<=pc; mcause<={irq,59'b0,trap_cause}; mtval<=tval;
                        status[12:11]<=priv; status[7]<=status[3]; status[3]<=0; priv<=3;
                    end
                end else if(mret) begin
                    priv<=status[12:11]; status[12:11]<=0; status[3]<=status[7]; status[7]<=1;
                    if(status[12:11]!=3) status[17]<=0;
                end else if(sret) begin
                    priv<={1'b0,status[8]}; status[8]<=0; status[1]<=status[5]; status[5]<=1; status[17]<=0;
                end else if(write) case(num)
`ifdef EXN_RV64_FD
                    12'h001,12'h002,12'h003: begin
                        status[14:13]<=3;
                        if(num[0]) flags<=data[4:0];
                        if(num[1]) frm<=num[0] ? data[7:5] : data[2:0];
                    end
`endif
                    12'h100: status<=(status & ~S_MASK) | (data & S_MASK);
                    12'h104: mie<=(mie & ~mideleg) | (data & mideleg);
                    12'h105: stvec<=data & ~64'd2;
                    12'h106: scounteren<=data & 7;
                    12'h140: sscratch<=data;
                    12'h141: sepc<=data & ~64'd1;
                    12'h142: scause<=data;
                    12'h143: stval<=data;
                    12'h144: if(mideleg[1]) pending[1]<=data[1];
                    12'h180: if(data[63:60]==0 || data[63:60]==8) satp<=data;
                    12'h300: begin
                        status<=64'ha00000000 | (data & M_MASK);
                        if(data[12:11]==2) status[12:11]<=0;
                    end
                    12'h302: medeleg<=data & 64'hb3ff;
                    12'h303: mideleg<=data & 64'h222;
                    12'h304: mie<=data & 64'haaa;
                    12'h305: mtvec<=data & ~64'd2;
                    12'h306: mcounteren<=data & 7;
                    12'h340: mscratch<=data;
                    12'h341: mepc<=data & ~64'd1;
                    12'h342: mcause<=data;
                    12'h343: mtval<=data;
                    12'h344: pending<=data & 64'h222;
                    12'hb00: cycles<=data;
                    12'hb02: retired<=data;
                    default: ;
                endcase
            end
        end
    end
endmodule
