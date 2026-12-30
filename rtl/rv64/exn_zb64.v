// RV64 Zba, Zbb and Zbs. Only the three integer opcode fields participate
// in decode. Word count operations ignore rs1[63:32].
module exn_zb64(
    input [6:0] op,funct,
    input [4:0] rs2,
    input [2:0] f,
    input [63:0] a,b,
    output reg valid,
    output reg [63:0] result
);
    wire word_op=op[3];
    wire [5:0] sh=op[5] ? b[5:0] : {funct[0],rs2};
    wire [63:0] mask=64'd1<<sh;
    wire [63:0] narrow={32'b0,a[31:0]};
    wire [63:0] src=word_op ? narrow : a;
    wire [63:0] rot_src=word_op ? {2{a[31:0]}} : a;
    wire [5:0] right=f[2] ? sh : -sh;
    wire [63:0] rotated=(rot_src>>right) | (rot_src<<(-right));
    wire [63:0] orc,rev,reverse_bits;
    genvar i;
    generate
        for(i=0;i<8;i=i+1) begin : bytes
            assign orc[8*i+:8]={8{|a[8*i+:8]}};
            assign rev[8*i+:8]=a[56-8*i+:8];
        end
        for(i=0;i<64;i=i+1) begin : bits
            assign reverse_bits[i]=src[63-i];
        end
    endgenerate
    function automatic [6:0] clz;
        input [63:0] v;
        integer j;
        begin
            clz=0;
            for(j=5;j>=0;j=j-1)
                if((v>>(64-(1<<j)))==0) begin
                    clz[j]=1;
                    v=v<<(1<<j);
                end
            if(v==0) clz=64;
        end
    endfunction
    function automatic [6:0] pop;
        input [63:0] v;
        integer j;
        begin
            pop=0;
            for(j=0;j<64;j=j+1) pop=pop+{6'b0,v[j]};
        end
    endfunction
    always @* begin
        valid=1;
        result=0;
        case(op)
            7'h33,7'h3b: case({funct,f})
                {7'h10,3'd2}: result=b+(src<<1);
                {7'h10,3'd4}: result=b+(src<<2);
                {7'h10,3'd6}: result=b+(src<<3);
                {7'h04,3'd0}: begin valid=word_op; result=b+narrow; end
                {7'h04,3'd4}: begin valid=word_op && rs2==0; result={48'b0,a[15:0]}; end
                {7'h30,3'd1},{7'h30,3'd5}:
                    result=word_op ? {{32{rotated[31]}},rotated[31:0]} : rotated;
                default: begin
                    valid=!word_op;
                    case({funct,f})
                        {7'h20,3'd4}: result=~(a^b);
                        {7'h20,3'd6}: result=a|~b;
                        {7'h20,3'd7}: result=a&~b;
                        {7'h05,3'd4},{7'h05,3'd6}: result=(($signed(a)<$signed(b))^f[1]) ? a : b;
                        {7'h05,3'd5},{7'h05,3'd7}: result=((a<b)^f[1]) ? a : b;
                        {7'h14,3'd1}: result=a|mask;
                        {7'h24,3'd1}: result=a&~mask;
                        {7'h34,3'd1}: result=a^mask;
                        {7'h24,3'd5}: result={63'b0,a[sh]};
                        default: valid=0;
                    endcase
                end
            endcase
            7'h13,7'h1b: case({funct[6:1],f})
                {6'h02,3'd1}: begin valid=word_op; result=narrow<<sh; end
                {6'h18,3'd5}: begin
                    valid=!word_op || !funct[0];
                    result=word_op ? {{32{rotated[31]}},rotated[31:0]} : rotated;
                end
                {6'h18,3'd1}: begin
                    valid=!funct[0];
                    case(rs2)
                        0: result={57'b0,clz(src)}-(word_op ? 64'd32 : 0);
                        1: result=src==0 && word_op ? 64'd32 : {57'b0,clz(reverse_bits)};
                        2: result={57'b0,pop(src)};
                        4: begin valid=!word_op && !funct[0]; result={{56{a[7]}},a[7:0]}; end
                        5: begin valid=!word_op && !funct[0]; result={{48{a[15]}},a[15:0]}; end
                        default: valid=0;
                    endcase
                end
                {6'h0a,3'd5}: begin valid=!word_op && sh==7; result=orc; end
                {6'h1a,3'd5}: begin valid=!word_op && sh==56; result=rev; end
                {6'h0a,3'd1}: begin valid=!word_op; result=a|mask; end
                {6'h12,3'd1}: begin valid=!word_op; result=a&~mask; end
                {6'h1a,3'd1}: begin valid=!word_op; result=a^mask; end
                {6'h12,3'd5}: begin valid=!word_op; result={63'b0,a[sh]}; end
                default: valid=0;
            endcase
            default: valid=0;
        endcase
    end
endmodule
