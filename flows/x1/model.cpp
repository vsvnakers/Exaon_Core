// Trace-driven design-space estimator. Reserve execution resources at the
// earliest known date, in program order. Younger independent instructions
// can fill holes in this calendar. This is not the RTL issue algorithm.
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <stdexcept>
#include <vector>
using namespace std;

#pragma pack(push,1)
struct Record { uint64_t pc; uint32_t ins; uint64_t addr,value; };
#pragma pack(pop)
static_assert(sizeof(Record)==28);
struct Config {
    const char *name;
    int width,rob,ld,st,mul,mshr,kib;
};
constexpr Config options[]={
    {"two",2,32,1,1,1,4,16}, {"four",4,64,2,1,1,16,64},
    {"six",6,256,3,2,2,16,64}, {"wide",8,256,3,2,2,16,64},
    {"ten",10,384,4,3,2,32,64}, {"rob64",8,64,3,2,2,16,64},
    {"ld2",8,256,2,2,2,16,64}, {"m4",8,256,3,2,2,4,64},
    {"small",8,256,3,2,2,16,16}, {"large",8,256,3,2,2,16,128}
};
struct Calendar {
    int date=-1,issued=0,loads=0,stores=0,muls=0;
};
struct Cache {
    struct Line { uint64_t tag=0; int ready=0; };
    vector<array<Line,4>> sets;
    vector<int> victim;
    int misses=0;
    explicit Cache(int kib):sets(kib*4),victim(sets.size()) {}
    int access(uint64_t address,int cycle,vector<int> &mshr) {
        uint64_t tag=address>>6;
        size_t i=tag%sets.size();
        for(const auto &l:sets[i]) if(l.tag==tag) return max(l.ready,cycle);
        misses++;
        auto port=min_element(mshr.begin(),mshr.end());
        *port=max(cycle,*port)+10;
        sets[i][victim[i]++%4]={tag,*port};
        return *port;
    }
};
void simulate(const vector<Record> &trace,const Config &c,const char *test) {
    array<int,32> ready{};
    array<uint8_t,4096> direction{};
    array<uint64_t,256> targets{};
    vector<int> commit(c.rob),mshr(c.mshr),stores(4*1024*1024/8);
    vector<Calendar> calendar(8192);
    Cache code(c.kib),data(c.kib);
    int front=0,decode=0,retire=0,retired=0,divider=0,branch=0;
    int start=-1,wrong=0,count=0;
    for(size_t n=0;n<trace.size();n++) {
        const auto &r=trace[n];
        uint32_t i=r.ins,op=i&127;
        bool cond=op==0x63,indirect=op==0x67,jump=op==0x6f,reg=op==0x33 || op==0x3b;
        bool load=op==3,store=op==0x23,system=op==0x73 || op==0xf;
        bool m=reg && (i>>25)==1,div=m && (i>>14&1),mul=m && !div;
        int a=(jump || op==0x17 || op==0x37 || (system && (i>>14&1))) ? 0 : (i>>15&31);
        int b=(cond || store || reg) ? (i>>20&31) : 0;
        int d=cond || store || op==0xf ? 0 : (i>>7&31);
        int &old=commit[n%c.rob];
        if(decode==c.width || (n && r.pc/64!=trace[n-1].pc/64 && decode)) { ++front; decode=0; }
        if(old>=front && n>=size_t(c.rob)) { front=old+1; decode=0; }
        if(!decode) front=code.access(r.pc,front,mshr);
        decode++;
        int t=max({front+2,ready[a],ready[b]});
        if(system) t=max(t,retire+1);
        if(div) t=max(t,divider);
        if(cond || indirect || jump) t=max(t,branch);
        size_t word=(r.addr>>3)%stores.size();
        if(load) t=max(t,stores[word]);
        for(;;++t) {
            if(t-front>=int(calendar.size())) throw runtime_error("calendar overflow");
            auto &q=calendar[t%calendar.size()];
            if(q.date!=t) q={t};
            if(q.issued>=c.width || (load && q.loads>=c.ld) ||
               (store && q.stores>=c.st) || (mul && q.muls>=c.mul)) continue;
            ++q.issued; q.loads+=load; q.stores+=store; q.muls+=mul;
            break;
        }
        int finish=t+(div ? 64 : mul ? 2 : 1);
        if(load) finish=data.access(r.addr,finish,mshr);
        if(div) divider=finish;
        if(store) stores[word]=finish;
        if(d) ready[d]=finish;
        int end=max(retire+(retired==c.width || system || store),finish);
        if(store) end+=1;
        if(end>retire) retired=0;
        retire=old=end; ++retired;
        if(cond || indirect || jump) {
            branch=t+1;
            uint64_t next=trace.at(n+1).pc;
            bool miss=false;
            if(cond) {
                auto &ctr=direction[(r.pc>>1)%direction.size()];
                bool taken=next!=r.pc+2 && next!=r.pc+4;
                miss=(ctr>=2)!=taken;
                ctr=clamp(int(ctr)+(taken ? 1 : -1),0,3);
            } else if(indirect) {
                auto &last=targets[(r.pc>>1)%targets.size()];
                miss=last!=next; last=next;
            }
            front=miss ? finish+1 : front+1; decode=0;
            wrong+=miss;
        }
        if(system) { front=retire+1; decode=0; }
        if(start>=0) ++count;
        if(op==0x73 && i>>20==0xb00) {
            if(start>=0) {
                printf("%s,%s,%d,%d,%.5f,%d,%d,%d\n",test,c.name,retire-start,count,
                       double(count)/(retire-start),wrong,code.misses,data.misses);
                return;
            }
            start=retire; wrong=code.misses=data.misses=0;
        }
    }
    throw runtime_error("missing timing window");
}
int main(int argc,char **argv) {
    if(argc!=3) return 2;
    ifstream f(argv[1],ios::binary|ios::ate);
    if(!f || f.tellg()<=0 || size_t(f.tellg())%sizeof(Record)) return 2;
    vector<Record> trace(size_t(f.tellg())/sizeof(Record));
    f.seekg(0);
    if(!f.read((char*)trace.data(),trace.size()*sizeof(Record))) return 2;
    for(const auto &config:options) simulate(trace,config,argv[2]);
}
