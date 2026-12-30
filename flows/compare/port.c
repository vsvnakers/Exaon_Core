#include <stdint.h>
static volatile uint32_t *const io = (uint32_t *)0x40000000;
static uint32_t cycles, retired, checksum;
#define READ(csr, dest) __asm__ volatile (".option push\n.option arch,+zicsr\ncsrr %0," #csr "\n.option pop" : "=r"(dest) :: "memory")
void initialise_board(void) {}
void start_trigger(void) {
    READ(minstret, retired);
    READ(mcycle, cycles);
}
void stop_trigger(void) {
    uint32_t end, inst;
    READ(mcycle, end);
    READ(minstret, inst);
    cycles = end - cycles;
    retired = inst - retired;
}
#ifdef COREMARK
#include "coremark.h"
#include <stdarg.h>
#include <string.h>
volatile ee_s32 seed1_volatile, seed2_volatile, seed3_volatile=0x66;
volatile ee_s32 seed4_volatile=ITERATIONS, seed5_volatile;
ee_u32 default_num_contexts=1;
void portable_init(core_portable *p,int *argc,char *argv[]) { p->portable_id=1; }
void portable_fini(core_portable *p) { p->portable_id=0; }
void start_time(void) { start_trigger(); }
void stop_time(void) { stop_trigger(); }
CORE_TICKS get_time(void) { return cycles; }
secs_ret time_in_secs(CORE_TICKS t) { return t/100000000u; }
// Short simulation. Check the 2K performance seed and all three reference CRCs.
static unsigned verified;
int ee_printf(const char *fmt,...) {
    va_list args;
    va_start(args,fmt);
    if (!strncmp(fmt,"seedcrc",7)) {
        if (va_arg(args,int)==0xe9f5) verified |= 1;
    } else if (!strncmp(fmt,"[%d]crc",7)) {
        (void)va_arg(args,int);
        unsigned value=va_arg(args,int);
        if (!strncmp(fmt+7,"list",4) && value==0xe714) verified |= 2;
        if (!strncmp(fmt+7,"matrix",6) && value==0x1fd7) verified |= 4;
        if (!strncmp(fmt+7,"state",5) && value==0x8e3a) verified |= 8;
        if (!strncmp(fmt+7,"final",5)) { checksum=value; verified |= 16; }
    }
    va_end(args);
    return 0;
}
#endif
void finish(unsigned status) {
#ifdef COREMARK
    if (verified!=31) status=32+verified;
#endif
#ifdef X1_UART
    // Identical post-measurement transport for P4, X1 and XS SimMMIO.
    volatile unsigned char *tx=(volatile unsigned char *)0x40600004;
    unsigned result[]={status, cycles, retired, checksum};
    *tx='@';
    for (int j=0;j<4;j++)
        for (int b=28;b>=0;b-=4)
            *tx="0123456789abcdef"[(result[j]>>b)&15];
    *tx='\n';
    __asm__ volatile ("fence iorw,iorw\nli a0,0\n.word 0x6b" ::: "a0","memory");
#else
    io[1]=cycles;
    io[2]=retired;
    io[3]=checksum;
    io[0]=status;
#endif
    for (;;) {}
}
