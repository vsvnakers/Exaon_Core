    .section .text.init
    .globl _start
    # Warm the same loop before timing it. s6/s7 trigger VECTOR_BENCH.
    # Each row measures 32 instructions at VL=16 plus loop overhead.
    .macro measure id, expected, operation:vararg
    li a0, \id
    li t1, 0
    li t0, 4
1:  \operation
    addi t0, t0, -1
    bnez t0, 1b
    bnez t1, 2f
    li t1, 1
    li t0, 32
    rdcycle s6
    j 1b
2:  rdcycle s7
    li t2, \expected
    vmsne.vx v0, v8, t2
    vcpop.m t3, v0
    bnez t3, fail
    .endm

_start:
    li t0, 0x200
    csrs mstatus, t0
    la t0, fail
    csrw mtvec, t0
    vsetivli zero, 16, e16, m2, tu, mu
    li t0, 256
    vmv.v.x v4, t0
    vsetivli zero, 16, e8, m1, tu, mu
    vid.v v1
    li t0, 64
    vmv.v.x v2, t0
    la a1, data
    measure 1, 64, vrgather.vv v8, v2, v1
    measure 2, 32, vsmul.vv v8, v2, v2
    measure 3, 64, vnclip.wi v8, v4, 2
    measure 4, 42, vluxei8.v v8, (a1), v1
    li a0, 0
fail:
    ebreak
    .data
    .balign 16
data: .fill 16, 1, 42
