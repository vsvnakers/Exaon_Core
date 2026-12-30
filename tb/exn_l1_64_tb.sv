// Compulsory, conflict and partial fills at one physical set. Addresses
// differing above 32 bits must not alias, even at the largest capacity.
module exn_l1_64_tb #(parameter BITS=10);
    reg clk=0,clear=1,lookup=0,fill=0,last=0,way=0;
    reg [63:3] addr;
    reg [63:0] data;
    wire [63:0] word;
    wire hit,selected;
    localparam [63:0] A=64'h80000000,B=64'h180000000,C=64'h280000000;
    exn_l1_64 #(.INDEX_BITS(BITS)) dut(.*);
    task tick;
        begin #1 clk=1; #1 clk=0; end
    endtask
    task check;
        input [63:0] address;
        input expected;
        begin
            lookup=1; addr=address[63:3]; tick; lookup=0;
            if(hit!==expected || (hit && word!==address))
                $fatal(1,"address=%h hit=%b data=%h expected hit=%b",address,hit,word,expected);
        end
    endtask
    task install;
        input [63:0] base;
        input [1:0] start;
        input integer beats;
        integer i;
        reg [1:0] off;
        begin
            check(base,0);
            way=selected;
            fill=1;
            for(i=0;i<beats;i=i+1) begin
                off=start+i;
                addr={base[63:5],off};
                data={addr,3'b0};
                last=i==3;
                tick;
            end
            fill=0; last=0;
        end
    endtask
    integer j;
    initial begin
        tick; clear=0;
        install(A,3,4); install(B,1,4);
        for(j=0;j<4;j=j+1) begin
            check(B+j*8,1); check(A+j*8,1);
        end
        // A was most recent. Even an interrupted replacement of B
        // must not publish a partly overwritten line under either tag.
        install(C,2,2);
        check(A,1); check(B,0); check(C+16,0);
        install(C,2,4); check(C+8,1); check(A+24,1);
        clear=1; tick; clear=0;
        check(A,0); check(C,0);
        $display("PASS L1 bits=%0d two-way conflict, tags, abort and clear",BITS);
    end
endmodule
