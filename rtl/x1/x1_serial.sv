// One irrevocable head operation at a time. No younger instructions can
// enter the ROB until retirement. RAM has a single writing hart. Other
// masters may read but cannot write behind the private L1 or reservation.
module x1_serial import x1_pkg::*; #(
    parameter word_t BASE=64'h80000000,LIMIT=64'h80400000
)(
    input logic clk,rst,restart,start,commit,
    input decode_t u,
    input word_t a,b,
    output logic busy,done,
    output logic [3:0] fault,
    output word_t result,
    input logic fp_enable,
    input logic [2:0] frm,
    output logic fp_dirty,
    output logic [4:0] fp_flags,
`ifdef EXN_X1_SYSTEM
    output word_t va,
    output logic translate,store,io_ar,io_r,
    output logic [2:0] io_size,
    input logic translated,arready,rvalid,bad,
    input logic [3:0] translation_fault,
    input word_t physical,rdata,
`endif
`ifdef X1_FP_OOO
    input fp_request_t fp_req,
    input fp_commit_t fp_commit,
    output word_t fp_regs[32],fp_value,
    output logic fp_accept,fp_return,
    output logic [7:0] fp_dest,
    output logic [4:0] fp_status,
`endif
    input logic drained,
    output logic probe,
    output word_t addr,
    input logic hit,joined,refill,failure,
    input logic [63:6] completed,
    input word_t data,
    output logic writing,
    output word_t payload,
    output logic [7:0] enables,
    input logic ack,write_error,store_ok,
    input word_t store_addr,
    input logic [7:0] store_mask
);
    typedef enum logic [3:0] {IDLE,DECODE,DRAIN,LOOKUP,FILL,WRITE,COMPUTE,FINISH,IO_ADDR,IO_READ} state_t;
    state_t state;
    ins_t i;
    word_t x,y,answer,value;
    wire [4:0] fn5=i[31:27];
    wire atomic=i[6:0]==7'h2f;
    wire lr=atomic && fn5==2;
    wire sc=atomic && fn5==3;
    wire narrow=i[14:12]==2;
    logic fp_load,fp_store,compute,ready;
    wire [1:0] size=i[13:12];
    wire [2:0] offset=addr[2:0];
`ifdef EXN_X1_SYSTEM
    wire int_load=i[6:0]==7'h03 && i[14:12]!=7;
    wire int_store=i[6:0]==7'h23 && !i[14];
    assign translate=state==DECODE && (int_load || int_store || atomic || fp_load || fp_store);
    assign store=int_store || fp_store || (atomic && !lr);
    assign io_ar=state==IO_ADDR;
    assign io_r=state==IO_READ;
    assign io_size={1'b0,size};
`else
    wire int_load=0,int_store=0;
    wire word_t physical=addr;
    wire translated=1;
    wire [3:0] translation_fault=0;
`endif
    wire misaligned=|(offset & ((3'd1<<size)-1'b1));
    wire in_ram=addr>=BASE && addr<LIMIT;
    logic reserved,reserved_w;
    word_t reserved_addr;
    wire match=reserved && reserved_addr==physical && reserved_w==narrow;
    wire [7:0] reserved_bytes=mask(reserved_addr,reserved_w ? 2 : 3);
    wire overlaps=store_addr[63:3]==reserved_addr[63:3] && |(store_mask & reserved_bytes);

    function automatic logic valid_amo(input ins_t op);
        if(op[14:12]!=2 && op[14:12]!=3) return 0;
        case(op[31:27])
            2: return op[24:20]==0;
            0,1,3,4,8,12,16,20,24,28: return 1;
            default: return 0;
        endcase
    endfunction

    // Sign extending both W operands also preserves their unsigned
    // ordering. Only bits 31:0 are stored for these operations.
    function automatic word_t modify(input logic [4:0] fn,input word_t lhs,rhs);
        case(fn)
            0: return lhs+rhs;
            1: return rhs;
            4: return lhs^rhs;
            8: return lhs|rhs;
            12: return lhs&rhs;
            16: return $signed(lhs)<$signed(rhs) ? lhs : rhs;
            20: return $signed(lhs)>$signed(rhs) ? lhs : rhs;
            24: return lhs<rhs ? lhs : rhs;
            28: return lhs>rhs ? lhs : rhs;
            default: return 0;
        endcase
    endfunction
    wire word_t old=extend(data,offset,i[14:12]);
    word_t fp_result,fp_data;
`ifdef EXN_RV64_FD
    logic to_x;
`ifdef X1_FP_OOO
    // A restart empties the ROB immediately. Flush the FPU on the next
    // edge, before any new issue, to keep ready off the trap feedback path.
    logic fp_kill;
    always_ff @(posedge clk) fp_kill<=!rst && restart;
`endif
    exn_fp64 fpu(.clk,.rst,.enable(fp_enable),.x,.frm,
`ifdef X1_FP_OOO
        .scalar_inst(i),.flush(fp_kill),.q_valid(fp_req.valid),.q_tag(fp_req.tag),
        .q_inst(fp_req.ins),.q_a(fp_req.a),.q_b(fp_req.b),.q_c(fp_req.c),
        .q_accept(fp_accept),.q_done(fp_return),.q_dest(fp_dest),
        .q_result(fp_value),.q_flags(fp_status),.regs(fp_regs),
        .q_write(fp_commit.valid),.q_rd(fp_commit.dest),.q_data(fp_commit.data),
`else
        .inst(i),
`endif
        .start(state==COMPUTE),.commit(commit && state==COMPUTE),
        .load_commit(commit && fp_load),.loaded(answer),.single_load(narrow),.load_rd(i[11:7]),
        .load(fp_load),.store(fp_store),.compute,.to_x,.ready,.dirty(fp_dirty),
        .accrued(fp_flags),.result(fp_result),.store_value(fp_data));
`else
    assign {fp_load,fp_store,compute,ready,fp_dirty,fp_flags}=0;
    assign fp_result=0;
    assign fp_data=0;
`endif
    assign busy=state!=IDLE;
    assign done=state==FINISH || (state==COMPUTE && ready) ||
                (state==WRITE && ack && !write_error);
    assign result=state==COMPUTE ? fp_result : answer;
    assign probe=state==LOOKUP;
    assign writing=state==WRITE;
    assign payload=value<<{offset,3'b000};
    assign enables=mask(addr,size);

    // A successful SC consumes the reservation as it starts, even if
    // its later bus response is an error. A failed SC sends no AW or W.
    always_ff @(posedge clk) begin
        if(rst || restart) reserved<=0;
        else if(commit && lr) begin
            reserved<=1; reserved_addr<=addr; reserved_w<=narrow;
        end else if((state==DECODE && translated && sc) || (store_ok && overlaps)) reserved<=0;
    end

    wire reading=lr || fp_load || int_load;
`ifdef EXN_X1_SYSTEM
    word_t original;
    assign va=state==DECODE ? addr : original;
    always_ff @(posedge clk) if(state==DECODE) original<=addr;
`endif
    always_ff @(posedge clk) begin
        if(rst || restart) begin
            state<=IDLE; fault<=0;
        end else case(state)
            IDLE: if(start) begin
                i<=u.ins; x<=a; y<=b; fault<=u.fault; answer<=0;
                case(u.ins[6:0])
                    7'h03,7'h07: addr<=a+{{52{u.ins[31]}},u.ins[31:20]};
                    7'h23,7'h27: addr<=a+{{52{u.ins[31]}},u.ins[31:25],u.ins[11:7]};
                    7'h2f: addr<=a;
                    default: addr<=0;
                endcase
                state<=DECODE;
            end
            DECODE: begin
                if(fault!=0) state<=FINISH;
                else if(compute) state<=COMPUTE;
                else if(!(int_load || int_store || fp_load || fp_store || (atomic && valid_amo(i)))) begin
                    fault<=2; state<=FINISH;
                end else if(!translated) state<=DECODE;
                else if(misaligned) begin
                    fault<=atomic ? (lr ? 5 : 7) : reading ? 4 : 6;
                    state<=FINISH;
                end else if(translation_fault!=0) begin
                    fault<=translation_fault; state<=FINISH;
                end else if(atomic && (physical<BASE || physical>=LIMIT)) begin
                    fault<=lr ? 5 : 7; state<=FINISH;
                end else if((fp_load || fp_store) && (physical<BASE || physical>=LIMIT)) begin
                    fault<=fp_load ? 5 : 7;
                    state<=FINISH;
                end else begin
                    // Even a failing SC observes acquire/release ordering.
                    answer<=word_t'(sc && !match);
                    value<=fp_store ? fp_data : y;
                    addr<=physical;
                    // A drained physical RAM request can use the next cycle.
                    if(drained && atomic)
                        state<=sc ? (match ? WRITE : FINISH) : LOOKUP;
                    else state<=DRAIN;
                end
            end
            // Conservatively apply both barriers for every aq/rl encoding.
            // Older writes already received B before this op reached head.
            DRAIN: if(drained) begin
                if(sc && answer[0]) state<=FINISH;
                else if(int_load && !in_ram) state<=IO_ADDR;
                else state<=sc || fp_store || int_store ? WRITE : LOOKUP;
            end
`ifdef EXN_X1_SYSTEM
            IO_ADDR: if(arready) state<=IO_READ;
            IO_READ: if(rvalid) begin
                answer<=extend(rdata,offset,i[14:12]);
                if(bad) fault<=5;
                state<=FINISH;
            end
`endif
            LOOKUP: begin
                if(hit) begin
                    answer<=old;
                    if(reading) state<=FINISH;
                    else begin
                        value<=modify(fn5,old,narrow ? sext32(y[31:0]) : y);
                        state<=WRITE;
                    end
                end else if(joined) state<=FILL;
            end
            FILL: if(refill && completed==addr[63:6]) begin
                if(failure) begin fault<=reading ? 5 : 7; state<=FINISH; end
                else state<=LOOKUP;
            end
            WRITE: if(ack) begin
                if(write_error) fault<=7;
                state<=commit ? IDLE : FINISH;
            end
            COMPUTE,FINISH: if(commit) state<=IDLE;
            default: state<=IDLE;
        endcase
    end
`ifdef X1_ASSERT
    always_ff @(posedge clk) if(!rst) begin
        assert(!start || !busy);
        assert(!commit || (done && fault==0));
        assert(!writing || ((int_store || in_ram) && !misaligned && !lr && !(sc && answer[0])));
        assert(!probe || (in_ram && !misaligned && !sc));
`ifdef EXN_RV64_FD
        if(state==COMPUTE) assert(to_x==fp_to_int(i));
`endif
    end
`endif
endmodule
