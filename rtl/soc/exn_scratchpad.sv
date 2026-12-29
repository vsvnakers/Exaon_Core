// 64 KiB uncached shared SRAM. Four byte lanes provide write strobes.
// Alternate read/write turns while both bursts are active. A stalled R
// beat stays stable because the SRAM holds its output during writes.
module exn_scratchpad import exn_bus_pkg::*; (
    input logic clk,rst, input req_t req,output rsp_t rsp
);
    logic reading,writing,rv,bv;
    logic [15:0] ra,wa;
    logic [7:0] remaining;
    logic [2:0] rs,ws;
    logic [6:0] rid,bid;
    logic last,turn;
    wire grant_w=writing && (!reading || turn);
    wire fetch=reading && !grant_w && (!rv || req.rready);
    wire store=req.wvalid && rsp.wready;
    assign rsp.rvalid=rv;
    assign rsp.bvalid=bv;
    assign rsp.arready=!reading && !rv;
    assign rsp.awready=!writing && !bv;
    assign rsp.wready=grant_w;
    assign rsp.rid=rid;
    assign rsp.bid=bid;
    assign rsp.rlast=last;
    assign rsp.rresp=0;
    assign rsp.bresp=0;
    for (genvar i=0; i<4; i++) begin : lanes
        exn_sram_bank #(.ADDR_BITS(14),.WIDTH(8)) bank(
            .clk,.en(fetch || (store && req.wstrb[i])),.we(store),
            .addr(fetch ? ra[15:2] : wa[15:2]),
            .wdata(req.wdata[8*i+:8]),.rdata(rsp.rdata[8*i+:8]));
    end
    always_ff @(posedge clk) begin
        if (rst) begin
            reading<=0; writing<=0; rv<=0; bv<=0; turn<=0;
        end else begin
            turn<=reading && writing && !turn;
            if (rv && req.rready) rv<=0;
            if (bv && req.bready) bv<=0;
            if (req.arvalid && rsp.arready) begin
                reading<=1; ra<=req.ar.addr[15:0]; rs<=req.ar.size;
                remaining<=req.ar.len; rid<=req.ar.id;
            end
            if (fetch) begin
                rv<=1; last<=remaining==0;
                if (remaining==0) reading<=0;
                remaining<=remaining-1'b1;
                ra<=ra+(16'd1<<rs);
            end
            if (req.awvalid && rsp.awready) begin
                writing<=1; wa<=req.aw.addr[15:0]; ws<=req.aw.size;
                bid<=req.aw.id;
            end
            if (store) begin
                wa<=wa+(16'd1<<ws);
                if (req.wlast) begin writing<=0; bv<=1; end
            end
        end
    end
endmodule
