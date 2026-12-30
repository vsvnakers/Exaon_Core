// Ordered read responses with many accepted addresses. Independent AW/W,
// delayed B, random read bubbles, and errors in noncritical beats.
#include "Vcv.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <deque>
#include <fstream>
#include <random>
#include <vector>

static constexpr uint64_t ram = 0x80000000, io = 0x40000000;
// Eight original faults, ten atomic faults/traps, two disabled FP
// accesses, one interrupt and (when enabled) six FP fault cases.
#ifdef X1_TEST_FD
static constexpr int expected_traps=27;
#else
static constexpr int expected_traps=21;
#endif
struct Burst { uint64_t line; int delay, beat; };
static int run(const char *path, unsigned seed, bool speculate) {
    std::mt19937 rng(seed);
    Vcv d;
    std::vector<uint64_t> memory(4*1024*1024/8);
    std::ifstream image(path, std::ios::binary);
    image.read((char*)memory.data(),memory.size()*8);
    if(!image.gcount()) return 2;
#ifdef X1_DEVICE_TEST
    // Stream independent lines, hits and an illegal MMIO line from a
    // second client. The device responses must retain request order.
    for(unsigned i=0;i<64*8;i++) memory[0x50000/8+i]=uint64_t(seed)<<32 | i;
    unsigned issued=0,returned=0;
    auto dev_addr=[](unsigned n) {
        return n%17==5 ? io : ram+0x50000+64*((n*13)%32);
    };
#endif
    std::deque<Burst> reads;
    bool aw=false,w=false,irq=false,interrupt_sent=false;
    uint64_t addr=0,data=0;
    int mask=0,delay=-1,traps=0,replays=0,ooo=0;
    unsigned peak=0;
    bool held_ar=false,held_aw=false,held_w=false;
    uint64_t old_ar=0,old_aw=0,old_data=0;
    int old_strb=0;
    int cycle=-5;
    auto fail=[&](const char *what) {
        fprintf(stderr,"seed=%u t=%d head=%llx fetch=%llx traps=%d replay=%d peak=%u %s\n",
                seed,cycle,d.head_pc,d.fetch_pc,traps,replays,peak,what);
        return 1;
    };
    for(;cycle<250000;cycle++) {
        d.clk=0; d.rst_n=cycle>=0; d.irq=irq;
#ifdef X1_DEVICE_TEST
        d.dev_valid=cycle>=0 && issued<128;
        d.dev_line=dev_addr(issued)>>6;
        d.dev_take=rng()%4!=0;
#endif
        d.m_axi_arready=reads.size()<16 && rng()%4!=0;
        d.m_axi_awready=!aw && rng()%3==0;
        d.m_axi_wready=!w && rng()%3==0;
        d.m_axi_bvalid=delay==0;
        d.m_axi_bresp=addr==ram+0x30000 && !(seed&1) ? 2 : 0;
        d.m_axi_bid=addr==ram+0x30000 && (seed&1) ? 1 : 0;
        d.m_axi_rvalid=0; d.m_axi_rid=0; d.m_axi_rresp=0; d.m_axi_rlast=0;
        if(!reads.empty()) {
            auto &r=reads.front();
            if(r.delay) --r.delay;
            else {
                d.m_axi_rvalid=1;
                d.m_axi_rdata=memory[(r.line-ram)/8+r.beat];
                d.m_axi_rlast=r.beat==7;
                if(r.line==ram+0x20000 && r.beat==int(seed%(seed%3==2 ? 7 : 8))) {
                    switch(seed%3) {
                    case 0: d.m_axi_rresp=2; break;
                    case 1: d.m_axi_rid=1; break;
                    default: d.m_axi_rlast=1; break;
                    }
                }
            }
        }
        d.eval();
        if(cycle>=0) {
#ifdef X1_DEVICE_TEST
            if(d.dev_valid && d.dev_ready) ++issued;
            if(d.dev_rsp && d.dev_take) {
                auto a=dev_addr(returned++);
                if(returned>issued || bool(d.dev_error)!=(a==io)) return fail("device response");
                if(a!=io) for(unsigned j=0;j<8;j++) {
                    auto v=uint64_t(d.dev_data[2*j+1])<<32 | d.dev_data[2*j];
                    if(v!=memory[(a-ram)/8+j]) return fail("device data/order");
                }
            }
#endif
            if(held_ar && (!d.m_axi_arvalid || old_ar!=d.m_axi_araddr)) return fail("unstable AR");
            if(held_aw && (!d.m_axi_awvalid || old_aw!=d.m_axi_awaddr)) return fail("unstable AW");
            if(held_w && (!d.m_axi_wvalid || old_data!=d.m_axi_wdata || old_strb!=d.m_axi_wstrb))
                return fail("unstable W");
            held_ar=d.m_axi_arvalid && !d.m_axi_arready; old_ar=d.m_axi_araddr;
            held_aw=d.m_axi_awvalid && !d.m_axi_awready; old_aw=d.m_axi_awaddr;
            held_w=d.m_axi_wvalid && !d.m_axi_wready; old_data=d.m_axi_wdata; old_strb=d.m_axi_wstrb;
            if(d.take_irq) {
                if(!interrupt_sent || aw || w || delay>=0) return fail("IRQ during AMO");
                irq=false;
            }
            traps+=d.take_irq || d.exception;
            replays+=d.replay; ooo+=d.reordered;
            if(d.m_axi_rvalid && d.m_axi_rready) {
                if(d.m_axi_rlast) reads.pop_front();
                else { ++reads.front().beat; reads.front().delay=rng()%4; }
            }
            if(d.m_axi_arvalid && d.m_axi_arready) {
                uint64_t a=d.m_axi_araddr;
                if(a<ram || a>=ram+memory.size()*8 || a%64 || d.m_axi_arlen!=7)
                    return fail("bad speculative read");
                reads.push_back({a,5+int(rng()%32),0});
                peak=std::max(peak,(unsigned)reads.size());
            }
            if(d.m_axi_awvalid && d.m_axi_awready) {
                aw=true; addr=d.m_axi_awaddr;
                if(addr==ram+0x10008) {
                    if(interrupt_sent) return fail("repeated AMO write");
                    interrupt_sent=true; irq=true;
                } else if(addr!=io && addr!=ram+0x30000 && addr!=ram+0x10000 &&
                   (addr<ram+0x3fff00 || addr>=ram+0x400000) && // C stack
                   (addr<ram || addr>=ram+0x1000)) return fail("wrong-path store");
            }
            if(d.m_axi_wvalid && d.m_axi_wready) {
                w=true; data=d.m_axi_wdata; mask=d.m_axi_wstrb;
            }
            if(aw && w && delay<0) delay=1+rng()%27;
            else if(delay>0) --delay;
            if(d.m_axi_bvalid && d.m_axi_bready) {
                if(addr==io) {
#ifdef X1_DEVICE_TEST
                    if(returned!=128) return fail("device progress");
#endif
                    if(data || mask!=15 || traps!=expected_traps || !interrupt_sent || irq || !ooo ||
                       (speculate ? !replays : replays!=0) || peak<3) return fail("signature/coverage");
                    return 0;
                }
                if(!d.m_axi_bresp && !d.m_axi_bid)
                    for(int b=0;b<8;b++) if(mask>>b&1)
                        ((uint8_t*)memory.data())[addr-ram+b]=data>>(8*b);
                delay=-1; aw=w=false;
            }
        }
        d.clk=1; d.eval();
    }
    return fail("timeout");
}
int main(int argc,char **argv) {
    if(argc!=4) return 2;
    Verilated::commandArgs(argc,argv);
    for(int i=1;i<=atoi(argv[2]);i++) if(run(argv[1],i,atoi(argv[3]))) return 1;
    printf("X1 recovery PASS (%s seeds)\n",argv[2]);
}
