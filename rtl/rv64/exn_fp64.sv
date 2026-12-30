// The scalar interface retains one instruction until completion. Quasar
// also accepts tagged, pipelined requests from its FP issue window.
// Moves preserve raw bits, including non-canonical NaNs.
module exn_fp64(
    input logic clk,rst,enable,start,commit,load_commit,single_load,
`ifdef X1_FP_OOO
    input logic [31:0] scalar_inst,
    input logic flush,q_valid,
    input logic [7:0] q_tag,
    input logic [31:0] q_inst,
    input logic [63:0] q_a,q_b,q_c,
    output logic q_accept,q_done,
    output logic [7:0] q_dest,
    output logic [63:0] q_result,
    output logic [4:0] q_flags,
    output logic [63:0] regs[32],
    input logic [7:0] q_write,
    input logic [7:0][4:0] q_rd,
    input logic [7:0][63:0] q_data,
`else
    input logic [31:0] inst,
`endif
    input logic [63:0] x,loaded,
    input logic [4:0] load_rd,
    input logic [2:0] frm,
    output logic load,store,compute,to_x,ready,dirty,
    output logic [63:0] result,store_value,
    output logic [4:0] accrued
);
    import fpnew_pkg::*;
`ifdef X1_FP_OOO
    wire [31:0] inst=q_valid ? q_inst : scalar_inst;
    wire [63:0] a=q_valid ? q_a : regs[inst[19:15]];
    wire [63:0] b=q_valid ? q_b : regs[inst[24:20]];
    wire [63:0] c=q_valid ? q_c : regs[inst[31:27]];
    wire [8:0] tag_in={q_valid,q_tag};
    wire kill=flush;
    wire queued=q_valid;
`else
    logic [63:0] regs[32];
    wire [63:0] a=regs[inst[19:15]], b=regs[inst[24:20]], c=regs[inst[31:27]];
    wire [8:0] tag_in=0;
    wire kill=0,queued=0;
`endif
    wire [8:0] tag_out;
    wire [6:0] op=inst[6:0];
    wire [4:0] rs2=inst[24:20];
    wire [2:0] f=inst[14:12];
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
        operands={c,b,a};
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
`ifdef X1_FP_OOO
        PipeRegs: {NUM_OPGROUPS*NUM_FP_FORMATS{32'd2}},
`else
        PipeRegs: '{default: 2},
`endif
        UnitTypes: DEFAULT_NOREGS.UnitTypes, PipeConfig: DISTRIBUTED};
    logic pending,in_ready,out_valid;
    logic [63:0] value;
    status_t flags;
    wire launch=(queued || (start && !pending)) && compute && !move;
`ifdef X1_FP_OOO
    assign q_accept=queued && in_ready;
    assign q_done=out_valid && tag_out[8] && !kill;
    assign q_dest=tag_out[7:0];
    assign q_result=value;
    assign q_flags=flags;
`endif
    fpnew_top #(.Features(RV64D),.Implementation(Impl),.TagType(logic [8:0]),.DivSqrtSel(THMULTI)) unit(
        .clk_i(clk),.rst_ni(!rst),.operands_i(operands),.op_i(operation),.op_mod_i(modifier),
        .src_fmt_i(src),.dst_fmt_i(dst),.int_fmt_i(ifmt),.rnd_mode_i(roundmode_e'(rounding ? rm : f)),
        .vectorial_op_i(1'b0),.tag_i(tag_in),.simd_mask_i('1),.flush_i(kill),
        .in_valid_i(launch),.in_ready_o(in_ready),.out_valid_o(out_valid),.out_ready_i(1'b1),
        .result_o(value),.status_o(flags),.tag_o(tag_out),.busy_o(),.early_valid_o());
    wire [63:0] moved=to_x ? a : x;
    assign result=!move ? value : inst[25] ? moved : {{32{!to_x || moved[31]}},moved[31:0]};
    assign ready=!compute || move || (out_valid && !tag_out[8]);
    assign accrued=(commit && compute && !move) ? flags : '0;
    assign dirty=load_commit || (commit && compute && (!to_x || |accrued));
    always_ff @(posedge clk) begin
        if(rst || kill || out_valid) pending<=0;
        else if(!queued && launch && in_ready) pending<=1;
`ifdef X1_FP_OOO
        for(int j=0;j<8;j++) if(q_write[j]) regs[q_rd[j]]<=q_data[j];
`endif
        if(load_commit) regs[load_rd]<=single_load ? {32'hffffffff,loaded[31:0]} : loaded;
        else if(commit && compute && !to_x) regs[inst[11:7]]<=result;
    end
endmodule
