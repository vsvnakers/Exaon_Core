typedef unsigned long u64;
_Static_assert(sizeof(u64) == 8, "LP64 required");
volatile u64 signature[2048] __attribute__((section(".signature")));
static const u64 limits[] = {0, ~0UL, 1UL << 63, 1UL << 31, 0xffffffffUL, 1, 32, 63};
static volatile union {
    u64 full;
    unsigned int words[2];
    unsigned short halves[4];
    unsigned char bytes[8];
} data;

// Use explicit instructions even when C division would be undefined.
#define OP(op) do { u64 r; __asm__ volatile (#op " %0,%1,%2" : "=r"(r) : "r"(x),"r"(y)); *out++ = r; } while (0)
void run(void) {
    volatile u64 *out = signature;
    u64 seed = 0x8badf00d12345678UL;
    for (unsigned i = 0; i < 64; ++i) {
        seed = seed * 6364136223846793005UL + 1;
        u64 x = i < 8 ? limits[i] : seed;
        u64 y = i < 8 ? limits[(i+7)%8] : (seed >> 17) ^ (seed << 49);
        OP(add); OP(sub); OP(sll); OP(srl); OP(sra); OP(slt); OP(sltu);
        OP(addw); OP(subw); OP(sllw); OP(srlw); OP(sraw);
        OP(mul); OP(mulh); OP(mulhsu); OP(mulhu); OP(mulw);
        OP(div); OP(divu); OP(rem); OP(remu);
        OP(divw); OP(divuw); OP(remw); OP(remuw);
        data.full = x;
        *out++ = data.words[i & 1];
        *out++ = (int)data.words[i & 1];
        data.halves[i & 3] = y;
        *out++ = data.halves[(i + 1) & 3];
        *out++ = (short)data.halves[i & 3];
        data.bytes[i & 7] = y >> 32;
        *out++ = (signed char)data.bytes[i & 7];
        *out++ = data.bytes[(i + 1) & 7];
        *out++ = data.full;
    }
}
