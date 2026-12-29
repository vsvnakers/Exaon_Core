// Check an entire raster including backpressure and rendering during scanout.
module exn_video_tb;
    logic clk=0,rst_n=0,valid=0,ready,error,rd_error;
    logic [13:0] offset,rd;
    logic [31:0] data,rdata,pixels;
    logic [3:0] strb=15;
    logic pixel_valid,pixel_ready=0,sof,eol,eof;
    exn_video dut(.*,.keys(3'd4),.mode(2'd1));
    int cycles=0;
    task automatic tick;
        #1; clk=1; #1; clk=0; #1;
        if (++cycles>40000) $fatal(1,"timeout");
    endtask
    task automatic send(input logic [13:0] addr,input logic [31:0] d,input bit fail=0);
        valid=1; offset=addr; data=d; #1;
        while (!ready) tick();
        if (error!=fail) $fatal(1,"response at %x data=%x",addr,d);
        tick(); valid=0;
    endtask
    task automatic rect(input int x,y,w,h,c);
        send('h3010,c);
        send('h3014,x|(y<<8)|((w-1)<<16)|((h-1)<<24));
    endtask
    task automatic check_frame(input bit second);
        logic [31:0] want;
        for (int n=0;n<2560;n++) begin
            pixel_ready=0; #1;
            while (!pixel_valid) tick();
            want=second ? 32'habababab : 32'h01010101;
            if (!second) case (n)
                0: want=32'hfe010101;
                1: want=32'hfefefefe;
                2: want=32'h010101fe;
                32,64: want=32'hffffffff;
                36,68: want=32'hffffffff;
                37,69: want=32'h01010101;
                128,160: want=32'h91919191;
                2559: want=32'hfe010101;
                default: ;
            endcase
            if (second && n==0) want=32'h44332211;
            if (n%5==0 || n==2559) repeat(3) tick();
            if (!pixel_valid || pixels!==want || sof!=(n==0) || eol!=(n%32==31) || eof!=(n==2559))
                $fatal(1,"frame %d word %d got %x expected %x",second,n,pixels,want);
            pixel_ready=1; tick();
        end
        pixel_ready=0;
    endtask
    initial begin
        tick(); rst_n=1;
        send('h3014,32'h0001007f,1);
        send('h3014,32'h01004f00,1);
        send('h3014,32'h80000000,1);
        send('h3030,3,1);
        send('h3034,32'h00030000,1);
        strb=1; send(0,1,1); strb=15;
        rect(0,0,128,80,1);
        rect(3,0,6,1,254);
        rect(0,1,4,2,255);
        send('h3030,'h100);
        send('h3034,'h01070110); // two rows, two words each
        rect(0,4,4,2,32'h24);
        send('h3034,'h81030400); // average white with RGB 1,1,0
        send('h3010,254); send('h3018,0); send('h301c,'h10000);
        send('h3014,32'h86064979); // only pixel (127,79)
        send('h3000,1);
        rect(0,0,128,80,171);
        send(0,32'h44332211);
        offset='h3000; valid=1; #1;
        if (ready) $fatal(1,"flip before end of scan");
        valid=0;
        check_frame(0);
        send('h3000,2);
        check_frame(1);
        rd='h3020; #1; if (rdata!=8) $fatal(1,"command count %d",rdata);
        rd='h3028; #1; if (rdata<2560) $fatal(1,"missing stalls");
        rd='h3004; #1; if (rdata!=4) $fatal(1,"input");
        rd='h3001; #1; if (!rd_error) $fatal(1,"illegal read");
        $display("PASS RGB332 scan, swap, stalls, edge spans, sprite, copy and blend");
        $finish;
    end
endmodule
