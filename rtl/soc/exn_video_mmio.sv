// CPU-side interceptor. The core issues at most one transaction per direction.
// Hold W until a local AW is captured, then retain B/R through backpressure.
module exn_video_mmio import exn_bus_pkg::*; (
    input logic clk,rst_n,
    input req_t cpu, output rsp_t rsp, output req_t ext, input rsp_t reply,
    input logic [2:0] keys, input logic [1:0] mode,
    output logic pixel_valid, input logic pixel_ready,
    output logic [31:0] pixels, output logic sof,eol,eof
);
    logic aw,b,r,invalid,ready,error,rd_error;
    logic [13:0] offset;
    logic [31:0] rd,held_data;
    logic [1:0] br,rr;
    wire target_w=cpu.awvalid && cpu.aw.addr[31:14]==18'h10400;
    wire target_r=cpu.arvalid && cpu.ar.addr[31:14]==18'h10400;
    wire bad=invalid || !cpu.wlast;
    exn_video engine(.clk,.rst_n,.valid(aw && cpu.wvalid && !bad),.ready,.error,
        .offset,.data(cpu.wdata),.strb(cpu.wstrb),.rd(cpu.ar.addr[13:0]),
        .rdata(rd),.rd_error,.keys,.mode,.pixel_valid,.pixel_ready,.pixels,.sof,.eol,.eof);
    always_comb begin
        ext=cpu; rsp=reply;
        if (target_w || aw || b) begin
            ext.awvalid=0; ext.wvalid=0; ext.bready=0;
            rsp.awready=!aw && !b; rsp.wready=aw && (bad || ready);
            rsp.bvalid=b; rsp.bresp=br; rsp.bid=0;
        end
        if (target_r || r) begin
            ext.arvalid=0; ext.rready=0;
            rsp.arready=!r; rsp.rvalid=r; rsp.rdata=held_data;
            rsp.rid=0; rsp.rlast=1; rsp.rresp=rr;
        end
    end
    always_ff @(posedge clk) begin
        if (!rst_n) begin aw<=0; b<=0; r<=0; end
        else begin
            if (target_w && rsp.awready) begin
                aw<=1; offset<=cpu.aw.addr[13:0];
                invalid<=cpu.aw.len!=0 || cpu.aw.size!=2;
            end
            if (aw && cpu.wvalid && rsp.wready && cpu.wlast) begin
                aw<=0; b<=1; br<=bad || error ? 2'b10 : 0;
            end
            if (b && cpu.bready) b<=0;
            if (target_r && rsp.arready) begin
                r<=1; held_data<=rd;
                rr<=rd_error || cpu.ar.size!=2 || cpu.ar.len!=0 ? 2'b10 : 0;
            end
            if (r && cpu.rready) r<=0;
        end
    end
endmodule
