    .section .text.init
    .globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li a0, 1
    li s0, 0
    .word 0xc10272d7  # vsetivli t0, 4, e32, m1, tu, mu
    .word 0x02058087  # vle8.v v1, (a1)
    .word 0x020601a7  # vse8.v v3, (a2)
    li t0, 3
    bne s0, t0, fail
    li a0, 0
fail:
    ebreak
    .balign 4
trap:
    csrr t0, mcause
    li t1, 2
    bne t0, t1, fail
    addi s0, s0, 1
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret
