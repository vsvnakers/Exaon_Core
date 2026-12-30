// Optional read hierarchy. L2 is private, L3 is shared with a trusted
// physical line reader. While a write drains, stop issuing new lookups.
// Preserve independent AW/W handshakes and invalidate on address acceptance.
module x1_outer import x1_pkg::*; #(
    parameter int L2_BITS=15,L3_BITS=19
)(
    input logic clk,rst,
    input logic dev_valid,dev_take,
    input logic [63:6] dev_line,
    output logic dev_ready,dev_rsp,dev_error,
    output logic [511:0] dev_data,
    input logic cpu_ar,cpu_rready,cpu_aw,cpu_w,cpu_bready,
    input word_t cpu_araddr,awaddr,
    output logic cpu_arready,cpu_rvalid,cpu_last,cpu_awready,cpu_wready,
    output word_t cpu_rdata,
    output logic [1:0] cpu_rresp,
    output logic arvalid,rready,awvalid,wvalid,
    output word_t araddr,
    input logic arready,rvalid,rlast,awready,wready,bvalid,
    input logic [4:0] rid,
    input logic [1:0] rresp,
    input word_t rdata
);
    wire idle;
    wire [63:6] line;
    wire [511:0] response;
    wire [7:0] errors;
    logic writing;
    logic [2:0] beat;
    wire take=cpu_rready && cpu_rvalid;
    assign cpu_last=beat==7;
    assign cpu_rdata=response[beat*64+:64];
    assign cpu_rresp={errors[beat],1'b0};
    assign araddr={line,6'b0};
    assign awvalid=idle && cpu_aw;
    assign wvalid=idle && cpu_w;
    assign cpu_awready=idle && awready;
    assign cpu_wready=idle && wready;
    always_ff @(posedge clk) begin
        if(rst) begin writing<=0; beat<=0; end
        else begin
            if(take) beat<=beat+1'b1;
            if(cpu_aw || cpu_w) writing<=1;
            if(cpu_bready && bvalid) writing<=0;
        end
    end
    /* verilator lint_off PINCONNECTEMPTY */
    exn_outer64 #(.L2_BITS(L2_BITS),.L3_BITS(L3_BITS),.PREFETCH(0)) hierarchy(
        .clk,.rst,.idle,.block_new(writing || cpu_aw || cpu_w),
        .invalidate(awvalid && awready && awaddr>=64'h80000000),
        .invalidate_line(awaddr[L3_BITS+5:6]),
        .cpu_valid(cpu_ar),.cpu_ready(cpu_arready),.cpu_line(cpu_araddr[63:6]),.cpu_prot(3'b0),
        .cpu_rsp(cpu_rvalid),.cpu_take(take && cpu_last),.cpu_data(response),.cpu_errors(errors),
        .dev_valid,.dev_take,.dev_line,.dev_ready,.dev_rsp,.dev_error,.dev_data,
        .arvalid,.arready,.arline(line),.arprot(),.rready,.rvalid,.rlast,.rerror(|rid || |rresp),.rdata);
    /* verilator lint_on PINCONNECTEMPTY */
endmodule
