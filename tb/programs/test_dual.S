    .section .text.init
    .globl _start
    .option norvc
_start:
    la t0, handler
    csrw mtvec, t0
    li s0, 16
    li s1, 0
    li s2, 0
    li s3, 0x80006000
    sw s0, 0(s3)
    .balign 16
loop:
    addi s1, s1, 1
    addi s2, s2, 2
    add t0, s1, s1
    bne t0, s2, fail           # RAW must split
    lw t1, 0(s3)
    addi t2, s1, 0
    addi t2, t1, 1             # WAW
    addi t3, t1, 1
    mul t4, t1, s1
    bne t2, t3, fail
    addi t5, s0, 0
    addi s0, s0, -1            # WAR reads old value
    add t6, s1, t5
    bnez s0, loop
    bne t6, t2, fail
    li t0, 256
    bne t4, t0, fail
    li s4, 0
    li s5, 0
    .balign 16
fault:
    lw t0, 1(s3)
    addi s4, s4, 1             # must only execute after mret
    li t1, 1
    bne s4, t1, fail
    bne s5, t1, fail
    li a0, 0
    ebreak
handler:
    bnez s4, fail
    csrr t0, mcause
    li t1, 4
    bne t0, t1, fail
    csrr t0, mepc
    la t1, fault
    bne t0, t1, fail
    addi t0, t0, 4
    csrw mepc, t0
    addi s5, s5, 1
    mret
fail:
    li a0, 1
    ebreak
