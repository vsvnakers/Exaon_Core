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
static u32 words[80*32];
static void point(int x,int y,int color) {
    if((unsigned)x<128 && (unsigned)y<80)
        ((unsigned char*)words)[y*128+x]=color;
}
static volatile u32 *fb;
static int accel;
#define REG(off) fb[(off)/4]
// Command coordinates are clipped on the CPU before packing.
static void fill(int x,int y,int w,int h,int color) {
    if(x<0) { w+=x; x=0; }
    if(y<0) { h+=y; y=0; }
    if(x+w>128) w=128-x;
    if(y+h>80) h=80-y;
    if(w>0 && h>0) {
        REG(0x3010)=color;
        REG(0x3014)=x|(y<<8)|((w-1)<<16)|((u32)(h-1)<<24);
    }
}
static void box(int x,int y,int w,int h,int color) {
    if(accel) { fill(x,y,w,h,color); return; }
    for(int j=y;j<y+h;j++) for(int i=x;i<x+w;i++) point(i,j,color);
}
static void sprite(int x,int y,int color,const unsigned char *rows) {
    if(!accel) {
        for(int j=0;j<7;j++) for(int i=0;i<7;i++)
            if(rows[j]&(64>>i)) point(x+i,y+j,color);
        return;
    }
    if(x>=0 && y>=0 && x<=121 && y<=73) {
        u32 lo=0,hi=0;
        for(int i=0;i<4;i++) lo|=(u32)rows[i]<<(8*i);
        for(int i=0;i<3;i++) hi|=(u32)rows[i+4]<<(8*i);
        REG(0x3018)=lo;
        REG(0x301c)=hi;
        REG(0x3010)=color;
        REG(0x3014)=0x86060000u|x|(y<<8);
        return;
    }
    for(int j=0;j<7;j++) for(int i=0;i<7;i++)
        if(rows[j]&(64>>i)) fill(x+i,y+j,1,1,color);
}
typedef struct { long long sec, ns; } stamp;
static stamp now(int clock) {
    stamp t;
    if(call(403,clock,(long)&t,0,0,0,0)) {
        SAY("CLOCK ERROR\n");
        for(;;) {}
    }
    return t;
}
static void duration(stamp start, stamp end) {
    u32 us=((u32)end.sec-(u32)start.sec)*1000000u+
           ((int)end.ns-(int)start.ns)/1000;
    char buf[11];
    for(int i=9;i>=0;i--) { buf[i]='0'+us%10; us/=10; }
    buf[10]='\n';
    call(64,1,(long)buf,11,0,0,0);
}
void _start(void) {
    SAY("EXAON LINUX PID1\n");
    long fd=call(56,-100,(long)"/dev/mem",2,0,0,0);
    long addr=call(222,0,16384,3,1,fd,0x41000);
    if(fd<0 || (u32)addr>=0xfffff001u) {
        SAY("DISPLAY MAP ERROR\n");
        for(;;) asm volatile("nop");
    }
    fb=(volatile u32*)addr;
    unsigned mode=REG(0x3008);
    accel=mode&1;
    stamp wall={0},cpu={0},deadline={0};
    int lane=1,lives=3,score=0;
    for(u32 frame=0;;frame++) {
        // Eight warm-up frames. Use absolute deadlines to avoid drift.
        if((mode&2) && frame>=8) {
            if(frame==8) {
                wall=deadline=now(1);
                cpu=now(2);
            } else {
                deadline.ns+=33333333;
                if(deadline.ns>=1000000000) { deadline.ns-=1000000000; deadline.sec++; }
                if(call(407,1,1,(long)&deadline,0,0,0)) {
                    SAY("SLEEP ERROR\n");
                    for(;;) {}
                }
                if(frame==136) {
                    stamp endcpu=now(2), endwall=now(1);
                    SAY("CPU_US "); duration(cpu,endcpu);
                    SAY("WALL_US "); duration(wall,endwall);
                    SAY("PACE DONE\n");
                    for(;;) {}
                }
            }
        }
        int key=fb[0x3004/4];
        int target=(frame/32+1)%3;
        if(key==3 || !lives) { lane=1; lives=3; score=0; }
        if(key==1 && lane) lane--;
        if(key==2 && lane<2) lane++;
        if(!key && frame%32==6) lane=target;
        // Give software the same four-pixel fill granularity as the blitter.
        if(accel) fill(0,0,128,80,0x01);
        else for(int i=0;i<80*32;i++) words[i]=0x01010101;
        for(int i=0;i<65;i++) {
            int x=(i*71-frame*(1+i%3))&127, y=10+i*37%70, color=i%3?0x26:0xb7;
            if(accel) fill(x,y,1,1,color);
            else point(x,y,color);
        }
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
        if(accel) fill(0,0,128,10,0x25);
        else for(int i=0;i<10*32;i++) words[i]=0x25252525;
        for(int i=0;i<lives;i++) sprite(4+10*i,1,0xed,(unsigned char[]){0,54,127,127,62,28,8});
        for(int i=0;i<(score%21);i++) box(121-4*i,3,3,4,0x1e);
        if(!accel) for(int i=0;i<128*80/4;i++) fb[i]=words[i];
        fb[0x3000/4]=frame+1;
        if(frame==3) SAY("STAR FERRY FRAME 4\n");
    }
}
