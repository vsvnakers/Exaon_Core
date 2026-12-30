// Shared Sv39 translations. One physical PMP lookup per cycle. The head LSU
// owns the lookup while it is translating. Walks never read device space.
module x1_mmu import x1_pkg::*; #(
    parameter word_t BASE=64'h80000000, LIMIT=64'h88000000
)(
    input logic clk,rst,flush,fetch,access,store,empty,
    input word_t fetch_va,data_va,satp,status,
    input logic [1:0] priv,
    output word_t physical,
    output logic ready,
    output logic [3:0] fault,
    output logic [63:12] page,
    output logic machine,execute,protect_write,
    input logic allow,
    output logic walk_ar,walk_r,
    output word_t walk_addr,
    input logic arready,rvalid,bad,
    input word_t rdata
);
    typedef enum logic [2:0] {IDLE,CHECK,ADDRESS,READ,ERROR} phase_t;
    phase_t phase;
    logic [31:0] valid;
    logic [26:0] vpn[32],saved;
    logic [43:0] ppn[32];
    logic [7:0] flags[32];
    logic [1:0] level;
    logic killed,was_data,bus_error;
    wire word_t va=access ? data_va : fetch_va;
    wire [4:0] idx=va[16:12];
    wire [1:0] mode=access && priv==3 && status[17] ? status[12:11] : priv;
    wire translated=mode!=3 && satp[63:60]==8;
    wire canonical=va[63:39]=={25{va[38]}};
    wire hit=valid[idx] && vpn[idx]==va[38:12];
    wire [7:0] p=flags[idx];
    wire permit=(mode==0 ? p[4] : !p[4] || (access && status[18])) && p[6] &&
        (!access ? p[3] : store ? p[2] && p[7] : p[1] || (status[19] && p[3]));
    wire [3:0] pf=!access ? 12 : store ? 15 : 13;
    wire [3:0] af=!access ? 1 : store ? 7 : 5;
    assign physical=translated ? {8'b0,ppn[idx],va[11:0]} : va;
    assign page=phase==CHECK ? walk_addr[63:12] : physical[63:12];
    assign machine=phase!=CHECK && mode==3;
    assign execute=phase!=CHECK && !access;
    assign protect_write=phase!=CHECK && access && store;
    assign walk_ar=phase==ADDRESS;
    assign walk_r=phase==READ;
    wire same=saved==va[38:12] && was_data==access;
    always_comb begin
        ready=phase==IDLE;
        fault=0;
        if(phase==ERROR && same) begin ready=1; fault=bus_error ? af : pf; end
        else if(translated && !canonical) fault=pf;
        else if(translated && !hit) ready=0;
        else if(translated && !permit) fault=pf;
        else if(!allow || (!access && !(physical>=BASE && physical<LIMIT) &&
            physical[63:12]!=52'h1)) fault=af;
    end
    wire [43:0] leaf=level==2 ? {rdata[53:28],saved[17:0]} :
                     level==1 ? {rdata[53:19],saved[8:0]} : rdata[53:10];
    wire misaligned=(level==2 && |rdata[27:10]) || (level==1 && |rdata[18:10]);
    always_ff @(posedge clk) begin
        if(rst) begin phase<=IDLE; valid<=0; killed<=0; end
        else begin
            if(flush) begin valid<=0; killed<=1; end
            case(phase)
                IDLE: if(!flush && (access || fetch) && translated && canonical && !hit && empty) begin
                    level<=2; saved<=va[38:12]; was_data<=access; killed<=0;
                    walk_addr<={8'b0,satp[43:0],va[38:30],3'b0};
                    phase<=CHECK;
                end
                CHECK: if(killed || flush) phase<=IDLE;
                else if(!allow || walk_addr<BASE || walk_addr>=LIMIT) begin
                    phase<=ERROR; bus_error<=1;
                end else phase<=ADDRESS;
                ADDRESS: if(arready) phase<=READ;
                READ: if(rvalid) begin
                    bus_error<=bad;
                    if(killed || flush) phase<=IDLE;
                    else if(bad || !rdata[0] || |rdata[63:54] || (rdata[2] && !rdata[1]))
                        phase<=ERROR;
                    else if(rdata[1] || rdata[3]) begin
                        if(misaligned) phase<=ERROR;
                        else begin
                            valid[saved[4:0]]<=1;
                            vpn[saved[4:0]]<=saved;
                            ppn[saved[4:0]]<=leaf;
                            flags[saved[4:0]]<=rdata[7:0];
                            phase<=IDLE;
                        end
                    end else if(level==0 || |rdata[7:6] || rdata[4]) phase<=ERROR;
                    else begin
                        walk_addr<={8'b0,rdata[53:10],level==2 ? saved[17:9] : saved[8:0],3'b0};
                        level<=level-1'b1; phase<=CHECK;
                    end
                end
                default: phase<=IDLE;
            endcase
        end
    end
endmodule
