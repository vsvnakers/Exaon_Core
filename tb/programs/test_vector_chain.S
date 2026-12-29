    .section .text.init
    .globl _start
    .option norvc
_start:
    li a0, 1
    li t0, 0x200
    csrs mstatus, t0
    la a1, scratch
    vsetivli t0, 16, e8, m1, tu, mu
    addi t1, t0, -16
    bnez t1, fail
    vmv.v.i v1, 3
    addi t1, t1, 1
    vmv.v.i v2, 1
    # Repeat warm so instruction misses cannot hide the overlap.
    li t2, 3
    .balign 32
loop:
    vadd.vi v3, v1, 2
    vredsum.vs v4, v3, v2
    vadd.vi v3, v1, 4
    vse8.v v3, (a1)
    vadd.vi v1, v1, 1
    addi t1, t1, 1
    addi t2, t2, -1
    bnez t2, loop
    li t0, 4
    bne t0, t1, fail
    li t0, 0x09090909
    li t1, 4
1:  lw t2, 0(a1)
    bne t0, t2, fail
    addi a1, a1, 4
    addi t1, t1, -1
    bnez t1, 1b
    vse8.v v4, (a1)
    lbu t0, 0(a1)
    li t1, 113
    bne t0, t1, fail
    # WAW, mask RAW and reduction seed RAW.
    vadd.vi v1, v1, 1
    vadd.vi v1, v1, 2
    vmseq.vi v0, v1, 9
    vadd.vi v1, v1, 1, v0.t
    vredsum.vs v1, v2, v1
    fence
    vse8.v v1, (a1)
    lbu t0, 0(a1)
    li t1, 26
    bne t0, t1, fail
    li a0, 0
fail:
    ebreak
    .section .bss
    .balign 16
scratch:
    .space 32
