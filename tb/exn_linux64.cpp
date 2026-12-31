#include "Vexn_soc64.h"
#include "Vexn_soc64___024root.h"
#if VM_TRACE_VCD
#include "verilated_vcd_c.h"
#endif
#include <cstdio>
#include <cinttypes>
#include <cstdlib>
#include <cstdint>
#include <deque>
#include <fstream>
#include <string>
#include <vector>

static Vexn_soc64 d;
static std::vector<uint64_t> ram(16<<20);
static bool memory(uint64_t addr) { return addr>=0x80000000 && addr<0x88000000; }
static std::string logbuf;
static void load(const char *path,unsigned off) {
    std::ifstream f(path,std::ios::binary|std::ios::ate);
    if (!f || f.tellg()<=0 || size_t(f.tellg())>ram.size()*8-off) std::exit(2);
    auto n=f.tellg();
    f.seekg(0);
    if(!f.read(reinterpret_cast<char*>(ram.data())+off,n)) std::exit(2);
}
static uint64_t read64(uint64_t a) {
    if(memory(a)) return ram[(a-0x80000000)/8];
    switch(a) {
        case 0x1000: return 0x0185959308700593ULL; // a1 = DTB
        case 0x1008: return 0x01f2929300100293ULL;
        case 0x1010: return 0x0002806700000513ULL; // hart 0, jump to firmware
        default: return 0;
    }
}
static void write64(uint64_t a,uint64_t v,unsigned en) {
    uint64_t mask=0;
    for(int j=0;j<8;j++) if(en>>j&1) mask|=255ULL<<(8*j);
    auto x=(read64(a)&~mask)|(v&mask);
    if(memory(a)) ram[(a-0x80000000)/8]=x;
}
int main(int argc,char**argv) {
    Verilated::commandArgs(argc,argv);
    if(argc!=4 && argc!=2) return 2;
    bool directed=argc==2;
#if VM_TRACE_VCD
    VerilatedVcdC wave;
    const char *path=directed ? std::getenv("X1_VCD") : nullptr;
    if(path) {
        Verilated::traceEverOn(true);
        d.trace(&wave,5);
        wave.open(path);
        if(!wave.isOpen()) return 2;
    }
#endif
    // On unmapped requests, exercise DECERR, wrong IDs and malformed RLAST.
    // Inject late responses in the latter two runs, independently of AW/W.
    auto mode=std::getenv("RV64_FAULT_MODE");
    unsigned fault=directed && mode ? std::atoi(mode) : 0;
    unsigned read_wait=0,write_wait=0,left=0;
    uint64_t next=0;
    bool poison=false,damaged=false,retried=false;
    load(argv[1],0);
    if(!directed) { load(argv[2],0x200000); load(argv[3],0x7000000); }
    uint64_t users=0,retired=0,pairs=0,reads=0,writes=0;
    bool stalled_ar=false,stalled_aw=false,stalled_w=false;
    uint64_t prev_ar=0,prev_aw=0,prev_w=0;
    unsigned prev_st=0,prev_ar_control=0,prev_aw_control=0;
    d.rlast=1;
    d.rx_valid=0; d.rx_data=0;
    d.rvalid=d.bvalid=d.rid=d.bid=0;
    d.rresp=d.bresp=0;
    uint64_t wa=0,wd=0;
    unsigned st=0;
    bool aw=false,w=false;
    struct Pending { uint64_t addr, data; unsigned strb; };
    std::deque<Pending> pending;
    unsigned deepest=0, forwarded=0;
    d.rst=1; d.clk=0; d.eval();
    for(uint64_t n=0;n<(directed ? 100000 : 1500000000);n++) {
        d.rst=n<4;
        d.arready=!read_wait && !d.rvalid && (!directed || n%5!=0);
        d.awready=!write_wait && !aw && !d.bvalid && n%3!=0;
        d.wready=!write_wait && !w && !d.bvalid && n%4!=0;
        d.clk=0; d.eval();
#if VM_TRACE_VCD
        // Sample settled inputs before the edge, then state before driving the next beat.
        if(path) wave.dump(4000*n);
#endif
#ifndef EXN_X1_SYSTEM
        // Include speculative hits, translated hits, critical responses,
        // single reads and the original value entering AMO execution.
        const auto *r=d.rootp;
        const auto state=r->exn_soc64__DOT__core__DOT__state;
        const auto fast=r->exn_soc64__DOT__core__DOT__fast_load;
        const auto bypass=r->exn_soc64__DOT__core__DOT__bypass;
        const auto ma=r->exn_soc64__DOT__core__DOT__cpu__DOT__maddr;
        const auto pa=fast && (state==0 || bypass) ? r->exn_soc64__DOT__core__DOT__cpu__DOT__maddr :
                                        r->exn_soc64__DOT__core__DOT__pa;
        const bool complete=state==10 || r->exn_soc64__DOT__core__DOT__critical;
        if(memory(pa) && (fast || state==7 || (complete && r->exn_soc64__DOT__core__DOT__is_data &&
           !r->exn_soc64__DOT__core__DOT__write_req && !r->exn_soc64__DOT__core__DOT__failed))) {
            auto got=fast ? r->exn_soc64__DOT__core__DOT__words :
                     state==7 ? r->exn_soc64__DOT__core__DOT__beat : r->exn_soc64__DOT__core__DOT__answer;
            uint64_t expected=read64(pa), mask=~0ull;
            if(bypass) {
                ++forwarded;
                unsigned nbytes=1u<<r->exn_soc64__DOT__core__DOT__size;
                mask=(~0ull>>(64-8*nbytes))<<(8*(ma&7));
                uint64_t known=0;
                for(auto entry:pending) if((entry.addr>>3)==(ma>>3)) {
                    for(int i=0;i<8;i++) if(entry.strb>>i&1) {
                        auto m=255ull<<(8*i);
                        known|=m;
                        expected=(expected&~m)|(entry.data&m);
                    }
                }
                if((known&mask)!=mask) return 14;
            }
            if((got^expected)&mask) {
                fprintf(stderr,"cache mismatch %" PRIx64 " expected %" PRIx64 " got %" PRIx64 "\n",
                        uint64_t(pa),expected,uint64_t(got));
                return 3;
            }
        }
        if(r->exn_soc64__DOT__core__DOT__store_done) {
            if(pending.empty() || wa!=(pending.front().addr&~7ull) ||
               wd!=pending.front().data || st!=pending.front().strb) return 15;
            pending.pop_front();
            if(r->exn_soc64__DOT__core__DOT__store_error) pending.clear();
        }
        if(r->exn_soc64__DOT__core__DOT__store_push) {
            pending.push_back({ma,r->exn_soc64__DOT__core__DOT__dw,r->exn_soc64__DOT__core__DOT__ds});
            if(pending.size()>4) return 16;
            if(pending.size()>deepest) deepest=pending.size();
        }
#endif
#ifdef EXN_X1_SYSTEM
        const auto count=d.rootp->exn_soc64__DOT__core__DOT__commits;
        retired+=count;
        users+=d.priv==0 ? count : 0;
        pairs+=count>=2;
#endif
        bool rr=d.rready && d.rvalid, br=d.bready && d.bvalid;
        bool ar=d.arready && d.arvalid;
        bool wrap=d.arlen==7 && d.arburst==2 && d.arsize==3 && !(d.araddr&7) && d.araddr>=0x80000000;
#ifdef EXN_X1_SYSTEM
        wrap=d.arlen==7 && d.arburst==1 && d.arsize==3 && !(d.araddr&63);
#endif
        if (ar && (d.arid || d.arsize>3 || (!wrap && (d.arlen || d.arburst!=1)))) return 5;
        if (d.awvalid && (d.awid || d.awlen || d.awsize>3 || d.awburst!=1)) return 6;
        if (d.wvalid && !d.wlast) return 7;
        if (directed) {
            const unsigned ar_control=d.arlen | d.arsize<<8 | d.arburst<<11 | d.arprot<<13 |
                d.arcache<<16 | d.arid<<20 | d.arlock<<21 | d.arqos<<22;
            const unsigned aw_control=d.awlen | d.awsize<<8 | d.awburst<<11 | d.awprot<<13 |
                d.awcache<<16 | d.awid<<20 | d.awlock<<21 | d.awqos<<22;
            if (stalled_ar && (!d.arvalid || d.araddr!=prev_ar || ar_control!=prev_ar_control)) return 9;
            if (stalled_aw && (!d.awvalid || d.awaddr!=prev_aw || aw_control!=prev_aw_control)) return 10;
            prev_ar_control=ar_control; prev_aw_control=aw_control;
            if (stalled_w && (!d.wvalid || d.wdata!=prev_w || d.wstrb!=prev_st)) return 11;
            stalled_ar=d.arvalid && !d.arready;
            stalled_aw=d.awvalid && !d.awready;
            stalled_w=d.wvalid && !d.wready;
            prev_ar=d.araddr; prev_aw=d.awaddr; prev_w=d.wdata; prev_st=d.wstrb;
        }
        uint64_t addr=d.araddr;
        if(directed && ar && wrap && !(d.arprot&4)) {
#ifdef EXN_X1_SYSTEM
            poison=!damaged && (addr&0xfff)==0x600;
#else
            poison=!damaged && (addr&0xfff)==0x638;
#endif
            if(damaged && (addr&0xfff)==0x600) retried=true;
        }
        if(d.awready && d.awvalid) { wa=d.awaddr; aw=true; }
        if(d.wready && d.wvalid) { wd=d.wdata; st=d.wstrb; w=true; }
        d.clk=1; d.eval();
#if VM_TRACE_VCD
        if(path) wave.dump(4000*n+2000);
#endif
        if(rr) d.rvalid=0;
        if(br) d.bvalid=0;
        if(read_wait && !--read_wait) d.rvalid=1;
        if(write_wait && !--write_wait) d.bvalid=1;
        if(ar) {
            reads++;
            left=wrap ? 8 : 1;
            next=addr;
        }
        if(ar || (rr && left)) {
            d.rdata=read64(next & ~7ULL);
            bool error=!memory(next) && !(next>=0x1000 && next<0x2000);
            next=(next & ~63ULL) | ((next+8)&63);
            --left;
            d.rresp=error && fault==0 ? 3 : 0;
            d.rid=error && fault==1;
            d.rlast=left==0;
            if(error && fault==2) {
                // Early RLAST for lines, missing RLAST on a single beat.
                d.rlast=left!=0;
                left=0;
            }
            if(poison && left==6) {
                d.rdata=~d.rdata;
                d.rresp=2;
                damaged=true;
                poison=false;
            }
            read_wait=3*fault;
            d.rvalid=read_wait==0;
        }
        if(aw && w) {
            writes++;
            write64(wa & ~7ULL,wd,st);
            d.bresp=!memory(wa) && fault!=1 ? 3 : 0;
            d.bid=!memory(wa) && fault==1;
            write_wait=fault==2 ? 48 : 5*fault;
            aw=w=false; d.bvalid=write_wait==0;
        }
        if(d.tx_valid) {
            putchar(d.tx_data); fflush(stdout);
            logbuf+=char(d.tx_data);
        }
#ifndef EXN_X1_SYSTEM
        users+=d.user_retire;
        retired+=d.retire+d.dual;
        pairs+=d.dual;
#endif
        if((directed && n%10000==0) || n%5000000==0) {
            fprintf(stderr,"%llu pc=%llx mode=%d\n",(unsigned long long)n,(unsigned long long)d.pc,d.priv);
        }
        if(n%65536==0 && logbuf.find("Kernel panic")!=std::string::npos) return 4;
        if(directed && logbuf.find("RV64 SYSTEM PASS")!=std::string::npos) {
            printf(" cycles=%llu retired=%llu pairs=%llu\n", (unsigned long long)n,
                   (unsigned long long)retired,(unsigned long long)pairs);
#ifndef EXN_X1_SYSTEM
            printf("store queue peak=%u forwarded=%u\n",deepest,forwarded);
            if(fault==2 && (deepest!=4 || !forwarded)) return 17;
#endif
            if(!damaged || !retried) {
                fprintf(stderr,"missing tail fault or line retry\n");
                return 13;
            }
            if (users!=1) {
                fprintf(stderr,"expected one U-mode commit, got %" PRIu64 "\n",users);
                return 12;
            }
            return pairs ? 0 : 8;
        }
        if(!directed && users && pairs && n%65536==0 &&
           logbuf.find("Run /init as init process")!=std::string::npos &&
           logbuf.find("Exaon Buildroot RV64")!=std::string::npos &&
#ifdef EXN_LP64D
           logbuf.find("EXAON LP64D PASS")!=std::string::npos &&
#endif
           logbuf.find("EXAON RV64 USERSPACE PASS")!=std::string::npos) {
            printf("axi_reads=%" PRIu64 " axi_writes=%" PRIu64 "\n",reads,writes);
            printf("cycles=%llu retired=%llu pairs=%llu user_commits=%llu\n",
                (unsigned long long)n,(unsigned long long)retired,
                (unsigned long long)pairs,(unsigned long long)users);
            return 0;
        }
    }
    return 1;
}
