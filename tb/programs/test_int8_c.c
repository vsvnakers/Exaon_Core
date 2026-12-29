// A tail-safe signed dot using standard intrinsics, without custom opcodes.
#include <riscv_vector.h>
#define N 67
static volatile int8_t a[N], b[N];
int main(void) {
    __asm__ volatile ("csrs mstatus, %0" :: "r"(0x200) : "memory");
    int32_t ref = 0, sum = 0;
    for (unsigned i = 0; i < N; ++i) {
        a[i] = (int8_t)(17*i - 128);
        b[i] = (int8_t)(41*i + 83);
        ref += (int32_t)a[i] * b[i];
    }
    for (unsigned i = 0; i < N;) {
        size_t n = __riscv_vsetvl_e8mf2(N - i);
        vint8mf2_t x = __riscv_vle8_v_i8mf2((const int8_t *)&a[i], n);
        vint8mf2_t y = __riscv_vle8_v_i8mf2((const int8_t *)&b[i], n);
        vint16m1_t p = __riscv_vwmul_vv_i16m1(x, y, n);
        vint32m1_t seed = __riscv_vle32_v_i32m1(&sum, 1);
        vint32m1_t s = __riscv_vwredsum_vs_i16m1_i32m1(p, seed, n);
        __riscv_vse32_v_i32m1(&sum, s, 1);
        i += n;
    }
    return ref != sum;
}
