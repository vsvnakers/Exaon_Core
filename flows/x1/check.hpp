#include <algorithm>
#include <cstring>
struct X1Check {
    std::ifstream ref;
    uint64_t checked=0,replays=0,ooo=0,wrong=0,branches=0,forward=0,conflicts=0,fold=0;
    uint64_t read_bank=0,write_bank=0,late=0,bypass=0;
    unsigned peak=0,window=0,max_issue=0,max_commit=0;
    int timer=0;
    explicit X1Check(const char *file):ref(file,std::ios::binary) {
        if(!ref) {fprintf(stderr,"Missing P4 trace %s\n",file); exit(1);}
    }
    void observe(Core &d, int t) {
        if(d.exception || d.take_irq || (t>0 && t%1000000==0 && !checked)) {
            fprintf(stderr,"trap=%d pc=%llx head=%llx fetch=%llx rob=%d t=%d\n",
                d.exception,d.fault_pc,d.head_pc,d.fetch_pc,d.occupancy,t);
            exit(3);
        }
        if(timer==1) {
            read_bank+=d.read_collision; write_bank+=d.write_collision;
            late+=d.late_operand; bypass+=d.bypassed;
            replays+=d.replay; ooo+=d.reordered; wrong+=d.missed; branches+=d.branch; conflicts+=d.conflict;
            forward+=d.forwarded; fold+=d.folded;
            peak=std::max(peak,unsigned(d.outstanding)); window=std::max(window,unsigned(d.occupancy));
            max_issue=std::max(max_issue,unsigned(d.issued)); max_commit=std::max(max_commit,unsigned(d.commits));
        }
        for(int j=0;j<d.commits && timer<2;j++) {
            uint64_t pc=0,addr=0,value=0;
            uint32_t ins=0;
            ref.read((char*)&pc,8).read((char*)&ins,4).read((char*)&addr,8).read((char*)&value,8);
            bool clock=(ins&127)==0x73 && ins>>20==0xb00;
            if(!ref || pc!=d.pc[j] || ins!=d.ins[j] || addr!=d.addresses[j] || (!clock && value!=d.values[j])) {
                fprintf(stderr,"Diverged at commit %llu cycle %d lane %d: P4 %llx %08x addr=%llx value=%llx, X1 %llx %08x addr=%llx value=%llx\n",
                        checked,t,j,pc,ins,addr,value,d.pc[j],d.ins[j],d.addresses[j],d.values[j]);
                exit(5);
            }
            ++checked;
            if(clock) ++timer;
        }
    }
    void finish() {
        if(timer!=2) {fprintf(stderr,"Incomplete timing window\n"); exit(5);}
        printf("ooo=%llu wrong=%llu branches=%llu conflicts=%llu forwarded=%llu fold=%llu peak=%u rob=%u issue=%u commit=%u replays=%llu checked=%llu read_bank=%llu write_bank=%llu late=%llu bypass=%llu\n",
               ooo,wrong,branches,conflicts,forward,fold,peak,window,max_issue,max_commit,replays,checked,read_bank,write_bank,late,bypass);
    }
};
