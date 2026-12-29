// Physical buffer ownership transfers through a clean and a clean+invalidate.
typedef unsigned int u32;
static volatile u32 *const ctl=(u32*)0x10010000;
static volatile u32 *const from=(u32*)0x80100000;
static volatile u32 *const to=(u32*)0x80200000;
static volatile u32 *const out=(u32*)0x40000000;
void finish(int status) {
    u32 cycles, retired;
    asm volatile("csrr %0,mcycle" : "=r"(cycles));
    asm volatile("csrr %0,minstret" : "=r"(retired));
    out[1]=cycles; out[2]=retired; out[3]=0; out[0]=status;
    for (;;) {}
}
static int copy(u32 src,u32 dst,u32 count) {
    ctl[0]=src; ctl[1]=dst; ctl[2]=count; ctl[3]=1;
    u32 timeout=100000;
    while ((ctl[3]&1) && --timeout) {}
    return timeout && ctl[3]==2;
}
int main(void) {
    ctl[4]=1;
    ctl[0]=(u32)from; ctl[1]=(u32)to+1; ctl[2]=4; ctl[3]=1;
    if (ctl[3]!=6) return 1;
    ctl[1]=(u32)from; ctl[3]=1;
    if (ctl[3]!=6) return 2;
    for (u32 i=0;i<256;i++) { from[i]=0xabcd0000+i; to[i]=i; }
    asm volatile("fence rw,rw" ::: "memory");
    if (!copy((u32)from,(u32)to,1024)) return 3;
    asm volatile("fence.i" ::: "memory");
    for (u32 i=0;i<256;i++) if (to[i]!=0xabcd0000+i) return 4;
    if (ctl[0x120/4]!=256 || ctl[0x12c/4]!=256) return 5;
    if (!ctl[0x140/4] || !ctl[0x160/4]) return 6;
    volatile u32 *sp=(u32*)0x50000000;
    if (!copy((u32)from,(u32)sp,1024)) return 7;
    for (u32 i=0;i<256;i++) if (sp[i]!=0xabcd0000+i) return 8;
    ((volatile unsigned char*)sp)[1]=0x34;
    if (sp[0]!=0xabcd3400) return 9;
    if (!copy((u32)sp,(u32)to,1024)) return 10;
    asm volatile("fence.i" ::: "memory");
    if (to[0]!=0xabcd3400 || to[255]!=0xabcd00ff) return 11;
    if (copy(0x5000fffc,(u32)to,8) || ctl[3]!=6) return 12;
    return 0;
}
