    .section .text.init
    .globl _start
    .option norvc
_start:
    la t0, trap
    csrw mtvec, t0
    li s0, 0
    li s1, -1
    li s2, 0
    li s3, 256
#ifdef EXN_ZBA_ZBB
    .option arch, +zba, +zbb
    .balign 16
loop:
    sh1add t0, s1, s2
    sh2add t1, s1, s2
    sh3add t2, s2, s1
    andn t3, s1, s2
    orn t4, s1, s2
    xnor t5, s1, s2
    min t0, s1, s2
    minu t1, s1, s2
    max t2, s1, s2
    maxu t3, s1, s2
    rol t4, s1, s2
    ror t5, s1, s2
    rori t6, s1, 31
    rori t0, s1, 0
    sext.b t1, s1
    sext.h t2, s1
    zext.h t3, s1
    clz t4, s2
    ctz t5, s2
    cpop t6, s1
    orc.b t0, s2
    rev8 t1, s1
    add t2, t1, t0
    # Repeat with new data and all rotate distances. DiffTest checks every write.
    lui t0, 0x9e378
    addi t0, t0, -1607
    add s1, s1, t0
    addi s2, s2, 1
    bltu s2, s3, loop
    # zext.h with a nonzero rs2 is reserved without Zbkb.
    .word 0x081042b3
#else
    # sh1add t0, s1, s2 must trap when extensions are disabled.
    .word 0x2124a2b3
#endif
    li t0, 1
    bne s0, t0, fail
    li a0, 0
    ebreak
trap:
    csrr t0, mcause
    li t1, 2
    bne t0, t1, fail
    addi s0, s0, 1
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret
fail:
    li a0, 1
    ebreak
