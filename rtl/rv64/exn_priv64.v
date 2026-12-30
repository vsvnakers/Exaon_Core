// Single hart M/S/U state. Unsupported CSRs trap (OpenSBI probes these).
module exn_priv64 #(parameter ENABLED=1)(
    input clk,rst,fire,
    input [63:0] pc,
    input [31:0] inst,
    input [63:0] a,
    input [3:0] fault,
    input [63:0] fault_addr,timer,
    input mtip,msip,meip,seip,retire,dual,
    output reg [1:0] priv,
    output reg [63:0] satp,status,
    output trap,
    output [3:0] trap_cause,
    output [63:0] target,
    output redirect,
    output reg [63:0] value
);
    localparam [63:0] S_MASK=64'hc0122, M_MASK=64'h7e19aa;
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
    reg known;
    always @* begin
        known=1;
        case(num)
            12'h100: value=status & (S_MASK | 64'h300000000);
            12'h104: value=mie & mideleg;
            12'h105: value=stvec;
            12'h106: value=scounteren;
            12'h140: value=sscratch;
            12'h141: value=sepc;
            12'h142: value=scause;
            12'h143: value=stval;
            12'h144: value=mip & mideleg;
            12'h180: value=satp;
            12'h300: value=status;
            12'h301: value=64'h8000000000141105; // RV64IMACSU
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
            12'hf11,12'hf12,12'hf13,12'hf14,12'hf15: value=0;
            default: begin known=0; value=0; end
        endcase
    end
    wire ecall=inst==32'h73,brk=inst==32'h100073;
    wire mret=inst==32'h30200073 && priv==3;
    wire sret=inst==32'h10200073 && priv!=0 && !(priv==1 && status[22]);
    wire sfence=sys && f==0 && inst[31:25]==9 && inst[11:7]==0 && priv!=0 && !(priv==1 && status[20]);
    wire wfi=inst==32'h10500073 && priv!=0;
    wire denied=(num==12'h180 && priv==1 && status[20]) ||
        (num[11:5]==7'h60 && priv!=3 && (!mcounteren[{1'b0,num[4:0]}] || (priv==0 && !scounteren[{1'b0,num[4:0]}])));
    wire illegal=sys && !(mret || sret || sfence || wfi || ecall || brk ||
        (csr && known && !denied && priv>=num[9:8] && !(write && num[11:10]==3)));
    wire [63:0] eligible=mip & mie & ((priv!=3 || status[3] ? ~mideleg : 0) |
        (priv==0 || (priv==1 && status[1]) ? mideleg : 0));
    wire irq=ENABLED && |eligible && fault==0;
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
            priv<=3; status<=64'ha00000000; satp<=0;
            medeleg<=0; mideleg<=0; mie<=0; pending<=0; mtvec<=0; stvec<=0;
            cycles<=0; retired<=0; mcounteren<=0; scounteren<=0;
            mepc<=0; sepc<=0; mcause<=0; scause<=0; mtval<=0; stval<=0;
            mscratch<=0; sscratch<=0;
        end else begin
            cycles<=cycles+1;
            retired<=retired+{63'b0,retire}+{63'b0,dual};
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
