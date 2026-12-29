// Real compiler-generated RVV code. Volatile scalar checks keep the
// reference independent of the compiler's auto-vectorizer.
#include <riscv_vector.h>
#define N 79
static volatile uint32_t x[N], y[N], z[N];
int main(void) {
    __asm__ volatile ("csrs mstatus, %0" :: "r"(0x200) : "memory");
    for (unsigned i = 0; i < N; ++i) {
        x[i] = i * 0x9356ab27u + 5;
        y[i] = i * 19 - 47;
    }
    for (unsigned i = 0; i < N;) {
        size_t n = __riscv_vsetvl_e32m1(N - i);
        vuint32m1_t a = __riscv_vle32_v_u32m1((const uint32_t *)&x[i], n);
        vuint32m1_t b = __riscv_vle32_v_u32m1((const uint32_t *)&y[i], n);
        vuint32m1_t c = __riscv_vmacc_vx_u32m1(b, 37, a, n);
        __riscv_vse32_v_u32m1((uint32_t *)&z[i], c, n);
        i += n;
    }
    for (unsigned i = 0; i < N; ++i)
        if (z[i] != x[i] * 37 + y[i]) return i + 1;
    // Strip-mine across eight registers, gather with a smaller index
    // group and compress the selected lanes into contiguous memory.
    unsigned written = 0;
    for (unsigned i = 0; i < N;) {
        size_t n = __riscv_vsetvl_e32m8(N - i);
        vuint8m2_t offsets = __riscv_vid_v_u8m2(n);
        offsets = __riscv_vsll_vx_u8m2(offsets, 2, n);
        vuint32m8_t data = __riscv_vluxei8_v_u32m8((const uint32_t *)&x[i], offsets, n);
        vbool4_t keep = __riscv_vmsltu_vx_u32m8_b4(data, 0x80000000u, n);
        vuint32m8_t packed = __riscv_vcompress_vm_u32m8(data, keep, n);
        size_t count = __riscv_vcpop_m_b4(keep, n);
        __riscv_vse32_v_u32m8((uint32_t *)&z[written], packed, count);
        written += count;
        i += n;
    }
    unsigned expected = 0;
    for (unsigned i = 0; i < N; ++i)
        if (x[i] < 0x80000000u && x[i] != z[expected++]) return N+i+1;
    return written != expected;
}
