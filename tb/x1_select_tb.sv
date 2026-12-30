// Compare the prefix network to a serial age scan, including wraparound
// and the class limits that apply before the cluster port limits.
module x1_select_tb;
    logic clk=0,clear=1;
    logic [7:0] h,chosen,rr_valid,rr_ooo,pick[8],rr_slot[8];
    logic [47:0] loads_wanted,stores_wanted,muls_wanted,divs_wanted,alu_wanted,skip_older;
    x1_select dut(.*);

    initial begin
        int nl,ns,nm,nd,used[2],g,j;
        logic [7:0] expected,slot[8],ooo;
        logic take;
        for(int trial=0;trial<4096;trial++) begin
            h=8'(trial); clear=(trial%17==0);
            loads_wanted=0; stores_wanted=0; muls_wanted=0; divs_wanted=0; alu_wanted=0;
            skip_older=48'({$urandom,$urandom});
            nl=0; ns=0; nm=0; nd=0;
            used[0]=0; used[1]=0; expected=0; ooo=0;
            for(int k=0;k<48;k++) begin
                take=0;
                case(trial<8 ? trial : $urandom_range(0,trial%2==0 ? 7 : 40))
                    0: begin loads_wanted[k]=1; take=nl<3; nl++; end
                    1: begin stores_wanted[k]=1; take=ns<2; ns++; end
                    2: begin muls_wanted[k]=1; take=nm<2; nm++; end
                    3: begin divs_wanted[k]=1; take=nd<1; nd++; end
                    4,5: begin alu_wanted[k]=1; take=1; end
                    default: ;
                endcase
                g=(int'(h)+k)&1;
                if(take && used[g]<4) begin
                    j=2*used[g]+g; used[g]++;
                    expected[j]=1; slot[j]=h+8'(k); ooo[j]=skip_older[k];
                end
            end
            #2;
            assert(chosen==expected);
            for(int i=0;i<8;i++) if(expected[i]) assert(pick[i]==slot[i]);
            clk=1; #2;
            assert(rr_valid==(clear ? 0 : expected));
            for(int i=0;i<8;i++) if(rr_valid[i])
                assert(rr_slot[i]==slot[i] && rr_ooo[i]==ooo[i]);
            clk=0; #2;
        end
        $display("X1 issue selection PASS (4096 windows)");
        $finish;
    end
endmodule
