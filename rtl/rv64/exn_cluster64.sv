// Optional hierarchy behind the unmodified AXI CPU. Device addresses
// are trusted physical RAM lines. Device responses remain in order.
// Writes, page walks, atomics and MMIO serialize with pending refills.
module exn_cluster64 #(
    parameter int L2_BITS=12,L3_BITS=15,
    parameter bit NEXT_LINE=1,
    parameter [63:0] RESET_PC=64'h1000, parameter PREDICT=1, PREFETCH=1, L1_BITS=11, LOAD_BYPASS=0)(
    input clk,rst,
    input dev_valid,dev_take,
    input [63:6] dev_line,
    output dev_ready,dev_rsp,dev_error,
    output [511:0] dev_data,
    output [63:0] araddr,awaddr,wdata,
    output [7:0] wstrb,
    output arvalid,rready,awvalid,wvalid,bready,
    input arready,rvalid,awready,wready,bvalid,
    output [7:0] arlen,awlen,
    output [2:0] arsize,awsize,arprot,awprot,
    output [1:0] arburst,awburst,
    output wlast,arid,awid,arlock,awlock,
    output [3:0] arcache,awcache,arqos,awqos,
    input rlast,rid,bid,
    input [1:0] rresp,bresp,
    input [63:0] rdata,timer,
    input mtip,msip,meip,seip,
    output [63:0] pc,
    output retire,dual,user_retire,
    output [1:0] priv
);
    wire [63:0] ca;
    wire [7:0] len;
    wire [2:0] size,prot;
    wire req,accept,ready,aw,w;
    wire outer_idle,outer_ar,outer_r,outer_accept,rsp;
    wire [63:6] line;
    wire [2:0] protection;
    wire [511:0] response;
    wire [7:0] errors;
    logic single_read,writing;
    logic [2:0] offset,beat;
    wire plain=req && len==0;
    wire block_new=single_read || plain || aw || w || writing;
    wire pass_addr=outer_idle && plain;
    wire beat_last=beat==7;
    wire consumed=rsp && ready;
    wire allow_write=outer_idle && !single_read;
    assign awvalid=aw && allow_write;
    assign wvalid=w && allow_write;
    assign arvalid=pass_addr || outer_ar;
    assign araddr=pass_addr ? ca : {line,6'b0};
    assign arprot=pass_addr ? prot : protection;
    assign arsize=pass_addr ? size : 3'd3;
    assign arlen=pass_addr ? 0 : 7;
    assign arburst=1; // aligned INCR on the outer bus
    assign accept=plain ? outer_idle && arready : outer_accept;
    assign rready=single_read ? ready : outer_r;

    always_ff @(posedge clk) begin
        if(rst) begin
            single_read<=0; writing<=0; beat<=0; offset<=0;
        end else begin
            if(pass_addr && arready) single_read<=1;
            if(single_read && rvalid && ready) single_read<=0;
            if(aw || w) writing<=1;
            if(bready && bvalid) writing<=0;
            if(req && accept) begin offset<=ca[5:3]; beat<=0; end
            if(consumed) begin offset<=offset+1'b1; beat<=beat+1'b1; end
        end
    end
    exn_outer64 #(.L2_BITS(L2_BITS),.L3_BITS(L3_BITS),.PREFETCH(NEXT_LINE)) outer(
        .clk,.rst,.block_new,.idle(outer_idle),
        .invalidate(awvalid && awready && awaddr>=64'h80000000),
        .invalidate_line(awaddr[L3_BITS+5:6]),
        .cpu_valid(req && len!=0),.cpu_ready(outer_accept),.cpu_line(ca[63:6]),.cpu_prot(prot),
        .cpu_rsp(rsp),.cpu_take(consumed && beat_last),.cpu_data(response),.cpu_errors(errors),
        .dev_valid,.dev_ready,.dev_line,.dev_rsp,.dev_take,.dev_data,.dev_error,
        .arvalid(outer_ar),.arready,.arline(line),.arprot(protection),
        .rvalid(rvalid && !single_read),.rlast,.rready(outer_r),.rerror(rid || |rresp),.rdata);
    /* verilator lint_off PINCONNECTEMPTY */
    exn_axi64 #(.RESET_PC(RESET_PC),.L1_BITS(L1_BITS),.PREDICT(PREDICT),.PREFETCH(PREFETCH),.LOAD_BYPASS(LOAD_BYPASS)) core(
        .arvalid(req),.arready(accept),.araddr(ca),.arlen(len),.arsize(size),.arprot(prot),.arburst(),
        .rready(ready),.rvalid(single_read ? rvalid : rsp),.rlast(single_read ? rlast : beat_last),
        .rid(single_read && rid),.rresp(single_read ? rresp : {errors[offset],1'b0}),
        .rdata(single_read ? rdata : response[64*offset+:64]),
        .awvalid(aw),.wvalid(w),.awready(allow_write && awready),.wready(allow_write && wready),.*);
    /* verilator lint_on PINCONNECTEMPTY */
endmodule
