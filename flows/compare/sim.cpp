// Same single-outstanding AXI RAM for both cores. Address accepted on edge n,
// first beat on n+1, then one beat/cycle. Independent read and write channels.
#if defined(CVA6) || defined(EX64)
#include "Vcv.h"
using Core = Vcv;
#else
#include "Vexn_axi4_top.h"
using Core = Vexn_axi4_top;
#endif
#include <cstdio>
#include <type_traits>
#include <cstdlib>
#include <cstdint>
#include <vector>
#include <fstream>

using Beat = std::conditional_t<sizeof(Core::m_axi_wdata)==8,uint64_t,uint32_t>;
constexpr unsigned bytes = sizeof(Beat);
constexpr uint32_t base = 0x80000000, io = 0x40000000;
struct Burst {
    uint32_t addr = 0, wrap = 0;
    int beats = 0, id = 0, step = 0;
    void start(uint64_t a, int len, int size, int burst, int tag) {
        const bool line = burst==2 && (len==3 || len==7) && size==3 && !(a&7);
        if (size > (bytes==8 ? 3 : 2) || (len && burst != 1 && !line) || a > UINT32_MAX) {
            fprintf(stderr,"Unsupported AXI burst %llx len=%d size=%d burst=%d\n",
                    (unsigned long long)a,len,size,burst);
            exit(2);
        }
        wrap = line ? ((len+1)*bytes-1) : 0;
        addr = a;
        beats = len+1;
        step = 1<<size;
        id = tag;
    }
    void next() {
        addr = wrap ? (addr & ~wrap) | ((addr+step) & wrap) : addr+step;
        --beats;
    }
};
#ifdef X1
#include "../x1/check.hpp"
#endif
int main(int argc,char **argv) {
#if defined(X1_REFERENCE) || defined(X1)
    if (argc != 4) return 2;
#else
    if (argc != 2 && argc != 3) return 2;
#endif
#ifdef ACT64
    if(argc!=3) return 2;
    const unsigned tohost=std::strtoul(argv[2],nullptr,16);
    const int latency=1, limit=2000000;
#else
    const int limit=bytes==8 ? 300000000 : 50000000;
    const int latency = argc >= 3 ? std::atoi(argv[2]) : 1;
    if (latency < 1 || latency > 64) return 2;
#endif
    int first_beat = 0;
    Verilated::commandArgs(argc,argv);
    Core d;
#ifdef X1_ACT
    d.irq=0;
#endif
#ifdef X1
    if (std::strncmp(argv[3],"+check=",7)) return 2;
    X1Check checker(argv[3]+7);
    d.irq=0;
#endif
    std::vector<Beat> ram(4*1024*1024/bytes);
    std::ifstream in(argv[1],std::ios::binary);
    in.read(reinterpret_cast<char*>(ram.data()),ram.size()*bytes);
    if (!in.eof() || !in.gcount()) return 2;
    Burst rd,wr;
    bool b=false, done=false;
    uint32_t result[8]={};
#if defined(X1) || defined(X1_REFERENCE)
    int digit=-1;
#endif
    Beat data=0;
    unsigned reads=0,writes=0;
    d.m_axi_rresp=d.m_axi_bresp=0;
#if !defined(CVA6) && !defined(EX64)
    d.uart_rx_valid=d.uart_rx_data=0;
#endif
    for(int t=-10;t<limit && !Verilated::gotFinish();++t) {
        d.clk=0; d.rst_n=t>=0;
        d.m_axi_arready=!rd.beats;
        d.m_axi_rvalid=rd.beats!=0 && t>=first_beat;
        d.m_axi_rdata=data;
        d.m_axi_rid=rd.id;
        d.m_axi_rlast=rd.beats==1;
        d.m_axi_awready=!wr.beats&&!b;
        d.m_axi_wready=wr.beats!=0;
        d.m_axi_bvalid=b;
        d.m_axi_bid=wr.id;
#ifdef ACT64
        d.m_axi_rresp=rd.addr-base>=ram.size()*bytes ? 3 : 0;
#endif
        d.eval();
        if(t>=0) {
#ifdef X1
            checker.observe(d,t);
#elif defined(X1_ACT)
            if(d.exception && !d.fault_pc) return 7;
            if(d.exception && t<2000) fprintf(stderr,"fault %u at %llx ins %x\n",d.exception,d.fault_pc,d.ins[0]);
#endif
            if(d.m_axi_rvalid && d.m_axi_rready) rd.next();
            if(d.m_axi_arvalid && d.m_axi_arready) {
                rd.start(d.m_axi_araddr,d.m_axi_arlen,d.m_axi_arsize,d.m_axi_arburst,d.m_axi_arid);
                first_beat=t+latency;
                ++reads;
            }
            if(b && d.m_axi_bready) b=false;
            if(d.m_axi_awvalid && d.m_axi_awready) {
                wr.start(d.m_axi_awaddr,d.m_axi_awlen,d.m_axi_awsize,d.m_axi_awburst,d.m_axi_awid);
#ifdef ACT64
                d.m_axi_bresp=(wr.addr-base>=ram.size()*bytes && (wr.addr&~7u)!=0x2004000 && wr.addr!=0x2000000) ? 3 : 0;
#endif
                ++writes;
            }
            if(d.m_axi_wvalid && d.m_axi_wready) {
                if((wr.beats==1)!=bool(d.m_axi_wlast)) return 3;
#ifdef ACT64
                if(wr.addr==tohost && (d.m_axi_wstrb&1)) {
                    unsigned code=d.m_axi_wdata;
                    if(code==1 || code==3) return code==1 ? 0 : 1;
                    if(code>=10 && code<128) putchar(code);
                }
                if(wr.addr-base>=ram.size()*bytes) { // MMIO or decode fault, no RAM write.
                } else
#endif
#if defined(X1) || defined(X1_REFERENCE)
                if((wr.addr&~7u)==0x40600000 && d.m_axi_wstrb==16) {
                    int ch=(d.m_axi_wdata>>32)&255;
                    if(digit<0 && ch=='@') digit=0;
                    else if(digit==32 && ch=='\n') done=true;
                    else if(digit>=0 && digit<32 && ((ch>='0' && ch<='9') || (ch>='a' && ch<='f'))) {
                        result[digit/8]=16*result[digit/8]+(ch<='9' ? ch-'0' : ch-'a'+10);
                        ++digit;
                    } else return 4;
                } else
#endif
                if(wr.addr>=io && wr.addr<io+32) {
                    unsigned off=(wr.addr-io) & ~(bytes-1);
                    if (d.m_axi_wstrb==0xf0 && bytes==8) off+=4;
                    else if (d.m_axi_wstrb!=15) return 4;
                    result[off/4]=d.m_axi_wdata >> (8*(off%bytes));
                    done=off==0;
                } else {
                    if(wr.addr-base>=ram.size()*bytes) { fprintf(stderr,"write %x t=%d\n",wr.addr,t); return 6; }
                    auto &word=ram.at((wr.addr-base)/bytes);
                    for(unsigned i=0;i<bytes;++i) if(d.m_axi_wstrb>>i&1) {
                        Beat mask=Beat(255)<<(8*i);
                        word=(word&~mask)|(d.m_axi_wdata&mask);
                    }
                }
                wr.next();
                b=!wr.beats;
            }
#ifdef ACT64
            if(rd.beats && rd.addr-base>=ram.size()*bytes) data=0;
            else
#endif
            if(rd.beats && rd.addr-base>=ram.size()*bytes) { fprintf(stderr,"read %x t=%d\n",rd.addr,t); return 6; }
            else if(rd.beats && (!d.m_axi_rvalid || d.m_axi_rready))
                data=ram.at((rd.addr-base)/bytes);
        }
        d.clk=1; d.eval();
        if(done) {
            d.final();
#ifdef X1
            checker.finish();
#endif
            printf("status=%u cycles=%u retired=%u crc=%x boot=%d reads=%u writes=%u\n",
                   result[0],result[1],result[2],result[3],t,reads,writes);
            return result[0] || !result[1] || !result[2];
        }
    }
    fprintf(stderr,"Timeout rd=%x wr=%x reads=%u writes=%u\n",rd.addr,wr.addr,reads,writes);
    return 1;
}
