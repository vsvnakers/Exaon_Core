// Independent single-cycle instruction/data ports, no stalls or cache misses.
#include "Vpeer.h"
#include <fstream>
#include <vector>
#include <cstdio>
constexpr unsigned base=0x80000000,io=0x40000000;
int main(int argc,char **argv) {
    if(argc!=2) return 2;
    Verilated::commandArgs(argc,argv);
    Vpeer d;
    std::vector<uint32_t> mem(1024*1024);
    std::ifstream in(argv[1],std::ios::binary);
    in.read(reinterpret_cast<char*>(mem.data()),mem.size()*4);
    if(!in.eof()||!in.gcount()) return 2;
    uint32_t res[8]={},ir=0,dr=0;
    bool iv=false,dv=false;
    d.clk=0; d.rst_n=1; d.eval(); // falling edge also resets gated clock domains
    for(int t=-12;t<100000000 && !Verilated::gotFinish();++t){
        d.clk=0;d.rst_n=t>=0;d.iv=iv;d.dv=dv;d.ir=ir;d.dr=dr;d.eval();
        iv=d.ireq&&t>=0;dv=d.dreq&&t>=0;
        bool done=false;
        if(iv){
            // SCR1 reset trampoline, then common mcountinhibit enable for CORE-V.
            unsigned pc=d.ia&~3u;
            if(pc==0x200) ir=0x800002b7; // lui t0,0x80000
            else if(pc==0x204) ir=0x00028067; // jr t0
            else if(pc==0x7fffff80) ir=0x32005073; // csrwi mcountinhibit,0
            else if(pc==0x7fffff84) ir=0x07c0006f; // jal zero,0x80000000
            else if(pc>=base && pc-base<mem.size()*4) ir=mem[(pc-base)/4];
            else ir=0;
        }
        if(dv){
            unsigned a=d.da&~3u;
            if(a>=io&&a<io+32&&d.we&&d.be==15){
                res[(a-io)/4]=d.wd;done=a==io;
            }else if(a>=base && a-base<mem.size()*4){
                auto &w=mem[(a-base)/4];
                dr=w;
                if(d.we) for(int i=0;i<4;i++) if(d.be>>i&1){
                    uint32_t mask=255u<<(i*8);
                    w=(w&~mask)|(d.wd&mask);
                }
            }else{fprintf(stderr,"Bad data address %x at %d\n",a,t);return 2;}
        }
        d.clk=1;d.eval();
        if(done){
            d.final();
            printf("status=%u cycles=%u retired=%u crc=%x boot=%d\n",res[0],res[1],res[2],res[3],t);
            return res[0]||!res[1]||!res[2];
        }
    }
    fprintf(stderr,"Timeout ia=%x da=%x\n",d.ia,d.da);
    return 1;
}
