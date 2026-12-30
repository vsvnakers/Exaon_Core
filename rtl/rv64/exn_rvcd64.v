// Zcd uses the RV64 doubleword offsets, with f0 legal for C.FLDSP.
module exn_rvcd64(input [15:0] c,output [31:0] inst,output bad);
    wire [31:0] base;
    wire unsupported;
    exn_rvc_dec #(.XLEN(64)) scalar(c,base,unsupported);
    wire fp=c[14:13]==1 && !c[0];
    wire [11:0] off=!c[1] ? {4'b0,c[6:5],c[12:10],3'b0} :
                   c[15] ? {3'b0,c[9:7],c[12:10],3'b0} : {3'b0,c[4:2],c[12],c[6:5],3'b0};
    wire [4:0] r=c[1] ? (c[15] ? c[6:2] : c[11:7]) : {2'b01,c[4:2]};
    wire [4:0] a=c[1] ? 5'd2 : {2'b01,c[9:7]};
    assign bad=!fp && unsupported;
    assign inst=!fp ? base : c[15] ? {off[11:5],r,a,3'd3,off[4:0],7'h27} :
                                    {off,a,3'd3,r,7'h07};
endmodule
