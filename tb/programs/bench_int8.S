    .section .text.init
    .globl _start
    .macro inputs
    la a0, x
    la a1, y
    li a2, 256
    .endm
_start:
    li sp, 0x8000fff0
    li t0, 0x200
    csrs mstatus, t0
    inputs
1:  mul t0, a2, a2
    sb t0, 0(a0)
    addi t0, a2, -17
    sb t0, 0(a1)
    addi a0, a0, 1
    addi a1, a1, 1
    addi a2, a2, -1
    bnez a2, 1b
    inputs
    jal scalar
    mv s1, a0
    inputs
    jal standard
    bne a0, s1, fail
    inputs
    jal exn_dot_i8
    bne a0, s1, fail
    inputs
    rdcycle s4
    jal scalar
    rdcycle s5
    bne a0, s1, fail
    inputs
    rdcycle s6
    jal standard
    rdcycle s7
    bne a0, s1, fail
    inputs
    rdcycle s8
    jal exn_dot_i8
    rdcycle s9
    bne a0, s1, fail
    # The exported kernel also accepts short, odd and unaligned buffers.
    li s2, 0
2:  inputs
    mv a2, s2
    jal exn_dot_i8
    mv s3, a0
    inputs
    mv a2, s2
    jal simple
    bne a0, s3, fail
    inputs
    addi a0, a0, 1
    mv a2, s2
    jal exn_dot_i8
    mv s3, a0
    inputs
    addi a0, a0, 1
    mv a2, s2
    jal simple
    bne a0, s3, fail
    addi s2, s2, 1
    li t0, 34
    bne s2, t0, 2b
    li a0, 0
    j finish
fail:
    li a0, 1
finish:
#ifdef EXN_INT8_SOC
    li t0, 0x40000000
    csrr t1, mcycle
    csrr t2, minstret
    sw t1, 4(t0)
    sw t2, 8(t0)
    sw s1, 12(t0)
    sw a0, 0(t0)
    j .
#else
    ebreak
#endif

simple:
    li t0, 0
    beqz a2, 4f
3:  lb t1, 0(a0)
    lb t2, 0(a1)
    mul t1, t1, t2
    add t0, t0, t1
    addi a0, a0, 1
    addi a1, a1, 1
    addi a2, a2, -1
    bnez a2, 3b
4:  mv a0, t0
    ret

    .balign 16
scalar:
    li t0, 0
5:  lb t1, 0(a0)
    lb t2, 0(a1)
    lb t3, 1(a0)
    lb t4, 1(a1)
    mul t1, t1, t2
    mul t3, t3, t4
    lb t2, 2(a0)
    lb t4, 2(a1)
    lb t5, 3(a0)
    lb t6, 3(a1)
    mul t2, t2, t4
    mul t5, t5, t6
    add t1, t1, t3
    add t0, t0, t1
    add t2, t2, t5
    addi a0, a0, 4
    addi a1, a1, 4
    add t0, t0, t2
    addi a2, a2, -4
    bnez a2, 5b
    mv a0, t0
    ret

    .balign 16
standard:
    vsetivli zero, 4, e32, m1, tu, mu
    vmv.v.i v6, 0
    # Both vector loops read the same four aligned words per operand.
6:  vsetivli zero, 4, e32, m1, tu, mu
    vle32.v v2, (a0)
    vle32.v v3, (a1)
    vsetivli zero, 16, e8, m1, tu, mu
    vwmul.vv v4, v2, v3
    vsetivli zero, 8, e16, m1, tu, mu
    vwredsum.vs v6, v4, v6
    vwredsum.vs v6, v5, v6
    addi a0, a0, 16
    addi a1, a1, 16
    addi a2, a2, -16
    bnez a2, 6b
    addi sp, sp, -16
    vsetivli zero, 1, e32, m1, tu, mu
    vse32.v v6, (sp)
    lw a0, 0(sp)
    addi sp, sp, 16
    ret
#include "../../flows/int8/dot.S"
    .bss
    .balign 16
x:  .zero 256
y:  .zero 256
