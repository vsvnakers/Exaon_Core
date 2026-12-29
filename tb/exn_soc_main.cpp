// AXI memory with one beat/cycle, pipelined addresses, independently delayed
// responses, interleaved reads, and B returning out of issue order.
#include "Vexn_soc_tb.h"
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <vector>
#include <algorithm>

struct Burst {
    unsigned addr=0, left=0, id=0, step=0;
    int due=0;
    void advance() { addr+=step; --left; }
};
int main(int argc,char **argv) {
    if (argc!=4 && argc!=5) return 2;
    Verilated::commandArgs(argc,argv);
    Vexn_soc_tb d;
    int mode=std::atoi(argv[2]);
    const bool prelude=mode>=5;
    if (prelude!=(argc==5) || mode<0 || mode>8) return 2;
    d.stress=mode!=0 && mode!=5;
    d.alternate=mode==3;
    d.local_only=mode==4;
    int delay=std::atoi(argv[3]);
    if (delay<1 || delay>128) return 2;
    constexpr unsigned base=0x80000000, io=0x40000000;
    std::vector<unsigned> ram((prelude?0x3000000:0xa10000)/4);
    std::ifstream in(argv[1],std::ios::binary);
    in.read((char*)ram.data(),4194304);
    if (!in.eof() || !in.gcount()) return 2;
    if (prelude) {
        std::ifstream boot(argv[4],std::ios::binary);
        boot.read(reinterpret_cast<char*>(ram.data()+0xa00000/4),4096);
        if (!boot.eof() || !boot.gcount()) return 2;
        ram[0xa01000/4]=mode==8?3:mode==7?1:0;
        for(unsigned i=0;i<0x1000000/4;i++) ram[0x1000000/4+i]=0xdead0000u^i;
    }
    unsigned copied=0;
    Burst r[8],w;
    int due[4]={},ids[4]={};
    int rr=-1,rb=-1,last=7;
    unsigned result[4]={},peak=0,reads=0;
    bool done=false,held=false;
    unsigned held_id=0,held_addr=0;
    for(int t=-8;t<60000000;t++) {
        d.rst_n=t>=0; d.clk=0;
        d.arready=mode!=2 || t%13!=5;
        d.awready=!w.left && (mode!=2 || t%11!=7);
        d.wready=w.left && (mode!=2 || t%7!=2);
        if(rr<0) for(int i=1;i<=8;i++) {
            int id=(last+i)&7;
            if(r[id].left && r[id].due<=t) {
                rr=id; d.rdata=ram.at((r[id].addr-base)/4); break;
            }
        }
        d.rvalid=rr>=0;
        d.rid=rr>=0?r[rr].id:0;
        d.rlast=rr>=0 && r[rr].left==1;
        d.rresp=d.bresp=0;
        if(rb<0) for(int i=3;i>=0;i--)
            if(due[i] && due[i]<=t) {rb=i; break;}
        d.bvalid=rb>=0; d.bid=rb>=0?ids[rb]:0;
        d.eval();
        if(t>=0) {
            if(held && (!d.arvalid || held_id!=d.arid || held_addr!=d.araddr)) return 7;
            held=d.arvalid && !d.arready; held_id=d.arid; held_addr=d.araddr;
            if(d.rvalid && d.rready) {r[rr].advance(); last=rr; rr=-1;}
            if(d.bvalid && d.bready) {due[rb]=0; rb=-1;}
            if(d.arvalid && d.arready) {
                auto &a=r[d.arid>>4];
                if(a.left || d.arsize>2) return 3;
                a={d.araddr,d.arlen+1u,d.arid,1u<<d.arsize,t+delay};
                ++reads;
                peak=std::max(peak,(unsigned)std::count_if(r,r+8,[](Burst x){return x.left!=0;}));
            }
            if(d.awvalid && d.awready) {
                if(w.left || d.awsize>2 || d.awid>=64 || due[d.awid>>4]) return 4;
                w={d.awaddr,d.awlen+1u,d.awid,1u<<d.awsize,0};
            }
            if(d.wvalid && d.wready) {
                if((w.left==1)!=bool(d.wlast)) return 5;
                if(w.addr>=io && w.addr<io+16) {
                    result[(w.addr-io)/4]=d.wdata; done=w.addr==io;
                } else {
                    if(prelude && (w.id>>4)==1) {
                        if(w.addr!=0x82000000+4*copied || d.wstrb!=15 ||
                           d.wdata!=(0xdead0000u^copied)) return 8;
                        ++copied;
                    }
                    auto &word=ram.at((w.addr-base)/4);
                    for(int i=0;i<4;i++) if(d.wstrb>>i&1) {
                        unsigned mask=255u<<(8*i);
                        word=(word&~mask)|(d.wdata&mask);
                    }
                }
                w.advance();
                if(!w.left) {
                    due[w.id>>4]=t+1+(mode==2?(t%9):0);
                    ids[w.id>>4]=w.id;
                }
            }
        }
        d.clk=1; d.eval();
        if(done) {
            if(prelude && (copied!=d.dma_words || (mode>=7 && !copied) ||
                            (mode<7 && copied) || copied==0x1000000/4)) return 9;
            printf("status=%u cycles=%u retired=%u crc=%x reads=%u peak=%u gpu=%u npu=%u dma=%u stall=%u latency=%u requests=%u l2=%u slc=%u pf=%u\n",
                result[0],result[1],result[2],result[3],reads,peak,d.gpu_lines,d.npu_lines,d.dma_words,
                d.cpu_stall,d.latency,d.cpu_reads,d.l2_hits,d.slc_hits,d.prefetched);
            d.final();
            return result[0] || !result[1] || (d.stress && (!d.gpu_lines || !d.npu_lines || (mode!=4 && peak<2)));
        }
    }
    fprintf(stderr,"timeout, dma=%u gpu=%u npu=%u\n",d.dma_words,d.gpu_lines,d.npu_lines);
    return 6;
}
