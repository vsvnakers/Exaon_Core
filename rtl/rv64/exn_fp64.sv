// One operation in flight. EX retains the instruction through completion.
// Moves preserve raw bits, including non-canonical NaNs.
module exn_fp64(
    input logic clk,rst,enable,start,commit,load_commit,single_load,
    input logic [31:0] inst,
    input logic [63:0] x,loaded,
    input logic [4:0] load_rd,
    input logic [2:0] frm,
    output logic load,store,compute,to_x,ready,dirty,
    output logic [63:0] result,store_value,
    output logic [4:0] accrued
);
    import fpnew_pkg::*;
    logic [63:0] regs[32];
    wire [6:0] op=inst[6:0];
    wire [4:0] rs2=inst[24:20];
    wire [2:0] f=inst[14:12];
    wire [63:0] a=regs[inst[19:15]], b=regs[rs2];
    assign store_value=b;
    assign load=enable && op==7'h07 && (f==2 || f==3);
    assign store=enable && op==7'h27 && (f==2 || f==3);

    operation_e operation;
    fp_format_e src,dst;
    int_format_e ifmt;
    logic modifier,move,legal,rounding;
    logic [2:0][63:0] operands;
    wire [2:0] rm=f==7 ? frm : f;
    always_comb begin
        operands={regs[inst[31:27]],b,a};
        operation=ADD;
        dst=inst[25] ? FP64 : FP32;
        src=dst;
        ifmt=rs2[1] ? INT64 : INT32;
        modifier=0;
        move=0;
        to_x=0;
        rounding=1;
        legal=1;
        case(op)
            7'h43,7'h47,7'h4b,7'h4f: begin
                operation=inst[3] ? FNMSUB : FMADD;
                modifier=inst[2];
            end
            7'h53: case(inst[31:27])
                0,1: begin
                    operands={b,a,64'd0};
                    modifier=inst[27];
                end
                2: operation=MUL;
                3: operation=DIV;
                4: begin operation=SGNJ; rounding=0; legal=f<=2; end
                5: begin operation=MINMAX; rounding=0; legal=f<=1; end
                8: begin
                    operation=F2F;
                    src=rs2[0] ? FP64 : FP32;
                    legal=rs2=={4'b0,!inst[25]};
                end
                11: begin operation=SQRT; legal=rs2==0; end
                20: begin operation=CMP; to_x=1; rounding=0; legal=f<=2; end
                24,26: begin
                    to_x=!inst[28];
                    operation=to_x ? F2I : I2F;
                    if(!to_x) operands[0]=x;
                    modifier=rs2[0];
                    legal=rs2<4;
                end
                28,30: begin
                    to_x=!inst[28];
                    move=f==0;
                    operation=CLASSIFY;
                    rounding=0;
                    legal=rs2==0 && (move || (to_x && f==1));
                end
                default: legal=0;
            endcase
            default: legal=0;
        endcase
        compute=enable && legal && !inst[26] && (!rounding || rm<=4);
    end

    localparam fpu_implementation_t Impl='{
        PipeRegs: '{default: 2}, UnitTypes: DEFAULT_NOREGS.UnitTypes, PipeConfig: DISTRIBUTED};
    logic pending,in_ready,out_valid;
    logic [63:0] value;
    status_t flags;
    wire launch=start && compute && !pending && !move;
    fpnew_top #(.Features(RV64D),.Implementation(Impl),.DivSqrtSel(THMULTI)) unit(
        .clk_i(clk),.rst_ni(!rst),.operands_i(operands),.op_i(operation),.op_mod_i(modifier),
        .src_fmt_i(src),.dst_fmt_i(dst),.int_fmt_i(ifmt),.rnd_mode_i(roundmode_e'(rounding ? rm : f)),
        .vectorial_op_i(1'b0),.tag_i(1'b0),.simd_mask_i('1),.flush_i(1'b0),
        .in_valid_i(launch),.in_ready_o(in_ready),.out_valid_o(out_valid),.out_ready_i(1'b1),
        .result_o(value),.status_o(flags),.tag_o(),.busy_o(),.early_valid_o());
    wire [63:0] moved=to_x ? a : x;
    assign result=!move ? value : inst[25] ? moved : {{32{!to_x || moved[31]}},moved[31:0]};
    assign ready=!compute || move || out_valid;
    assign accrued=(commit && compute && !move) ? flags : '0;
    assign dirty=load_commit || (commit && compute && (!to_x || |accrued));
    always_ff @(posedge clk) begin
        if(rst || out_valid) pending<=0;
        else if(launch && in_ready) pending<=1;
        if(load_commit) regs[load_rd]<=single_load ? {32'hffffffff,loaded[31:0]} : loaded;
        else if(commit && compute && !to_x) regs[inst[11:7]]<=result;
    end
endmodule
