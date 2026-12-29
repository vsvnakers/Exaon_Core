    # One binary and the same warm buffers for both kernels. Each iteration
    # computes four independent 32-bit wrapping products plus an addend.
    .section .text.init
    .globl _start
_start:
    li t0, 0x200
    csrs mstatus, t0
    vsetivli zero, 4, e32, m1, tu, mu
    li s0, 37
    la a1, x
    la a2, y
    li t0, 128
init:
    mul t1, t0, s0
    sw t1, 0(a1)
    neg t1, t0
    sw t1, 0(a2)
    addi a1, a1, 4
    addi a2, a2, 4
    addi t0, t0, -1
    bnez t0, init
    # Warm up code, data and predictor before recording the two windows.
    jal scalar
    jal vector
    rdcycle s4
    jal scalar
    rdcycle s5
    rdcycle s6
    jal vector
    rdcycle s7
    la a1, ref
    la a2, out
    li t0, 128
    li a0, 1
check:
    lw t1, 0(a1)
    lw t2, 0(a2)
    bne t1, t2, fail
    li t3, 1368
    mul t3, t0, t3
    bne t1, t3, fail
    addi a1, a1, 4
    addi a2, a2, 4
    addi t0, t0, -1
    bnez t0, check
    li a0, 0
fail:
    ebreak

    .balign 16
scalar:
    la a1, x
    la a2, y
    la a3, ref
    li a4, 32
1:  lw t0, 0(a1)
    lw t1, 4(a1)
    lw t2, 8(a1)
    lw t3, 12(a1)
    mul t0, t0, s0
    mul t1, t1, s0
    mul t2, t2, s0
    mul t3, t3, s0
    lw t4, 0(a2)
    lw t5, 4(a2)
    lw t6, 8(a2)
    lw a5, 12(a2)
    add t0, t0, t4
    add t1, t1, t5
    add t2, t2, t6
    add t3, t3, a5
    sw t0, 0(a3)
    sw t1, 4(a3)
    sw t2, 8(a3)
    sw t3, 12(a3)
    addi a1, a1, 16
    addi a2, a2, 16
    addi a3, a3, 16
    addi a4, a4, -1
    bnez a4, 1b
    ret

    .balign 16
vector:
    la a1, x
    la a2, y
    la a3, out
    li a4, 32
2:  vle32.v v1, (a1)
    vle32.v v2, (a2)
    vmacc.vx v2, s0, v1
    vse32.v v2, (a3)
    addi a1, a1, 16
    addi a2, a2, 16
    addi a3, a3, 16
    addi a4, a4, -1
    bnez a4, 2b
    ret
    .bss
    .balign 64
x:   .zero 512
y:   .zero 512
ref: .zero 512
out: .zero 512
