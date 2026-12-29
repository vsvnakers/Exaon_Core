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
    return 0;
}
