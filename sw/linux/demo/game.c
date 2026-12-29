// Star Ferry. Minimal RV32 Linux PID 1, no libc. Collect green cells, avoid red rocks.
typedef unsigned int u32;
void *memcpy(void *d,const void *s,unsigned n) { for(unsigned i=0;i<n;i++) ((char*)d)[i]=((const char*)s)[i]; return d; }
static long call(long n,long x,long y,long z,long a,long b,long c) {
    register long a0 asm("a0")=x,a1 asm("a1")=y,a2 asm("a2")=z;
    register long a3 asm("a3")=a,a4 asm("a4")=b,a5 asm("a5")=c,a7 asm("a7")=n;
    asm volatile("ecall":"+r"(a0):"r"(a1),"r"(a2),"r"(a3),"r"(a4),"r"(a5),"r"(a7):"memory");
    return a0;
}
#define SAY(s) call(64,1,(long)(s),sizeof(s)-1,0,0,0)
static unsigned char pixels[80][128] __attribute__((aligned(4)));
static void box(int x,int y,int w,int h,int color) {
    for(int j=y;j<y+h;j++) for(int i=x;i<x+w;i++)
        if((unsigned)i<128 && (unsigned)j<80) pixels[j][i]=color;
}
static void sprite(int x,int y,int color,const unsigned char *rows) {
    for(int j=0;j<7;j++) for(int i=0;i<7;i++)
        if(rows[j]&(64>>i)) box(x+i,y+j,1,1,color);
}
void _start(void) {
    SAY("EXAON LINUX PID1\n");
    long fd=call(56,-100,(long)"/dev/mem",2,0,0,0);
    long addr=call(222,0,16384,3,1,fd,0x41000);
    if(fd<0 || (u32)addr>=0xfffff001u) {
        SAY("DISPLAY MAP ERROR\n");
        for(;;) asm volatile("nop");
    }
    volatile u32 *fb=(volatile u32*)addr;
    int lane=1,lives=3,score=0;
    for(u32 frame=0;;frame++) {
        int key=fb[0x3004/4];
        int target=(frame/32+1)%3;
        if(key==3 || !lives) { lane=1; lives=3; score=0; }
        if(key==1 && lane) lane--;
        if(key==2 && lane<2) lane++;
        if(!key && frame%32==6) lane=target;
        box(0,0,128,80,0x01);
        for(int i=0;i<65;i++) pixels[10+i*37%70][(i*71-frame*(1+i%3))&127]=i%3?0x26:0xb7;
        for(int j=0;j<3;j++) {
            int x=121-(frame%32)*4, y=18+22*j;
            if(frame%32==26 && lane==j) { if(j==target) score++; else lives--; }
            if(j==target) {
                sprite(x,y,0x1e,(unsigned char[]){8,28,62,127,62,28,8});
                box(x+2,y+2,2,2,0xff);
            } else {
                sprite(x,y,0xe8,(unsigned char[]){28,62,119,127,63,62,12});
                box(x+2,y+3,2,2,0x81);
            }
        }
        int y=18+22*lane;
        box(8,y+3,6+(frame&1),1,0xf8);
        sprite(14,y,0xff,(unsigned char[]){96,48,126,127,126,48,96});
        box(16,y+2,3,2,0x1f);
        box(0,0,128,10,0x25);
        for(int i=0;i<lives;i++) sprite(4+10*i,1,0xed,(unsigned char[]){0,54,127,127,62,28,8});
        for(int i=0;i<(score%21);i++) box(121-4*i,3,3,4,0x1e);
        for(int i=0;i<128*80/4;i++) fb[i]=((u32*)pixels)[i];
        fb[0x3000/4]=frame+1;
        if(frame==3) SAY("STAR FERRY FRAME 4\n");
    }
}
