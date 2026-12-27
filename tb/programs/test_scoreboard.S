    .section .text.init
    .globl _start
_start:
    li s0, -7
    li s1, 9
    li s2, 0x80006000
    li s3, 12
    li s4, 0x8001fffe
    sw s4, 0(s2)

    # Warm the loop so front-end misses cannot hide a serialized multiplier.
    .balign 16
loop:
    mul    t0, s0, s1
    mulh   t1, s0, s1
    mulhsu t2, s0, s1
    mulhu  t3, s0, s1
    add    t4, t2, t3
    li t5, 7
    bne t4, t5, fail
    li t5, -63
    bne t0, t5, fail
    li t5, -1
    bne t1, t5, fail

    # Youngest producer must win for both operands and for WAW.
    mul t0, s1, s1
    mul t0, s0, s1
    add t0, t0, t0
    li t1, -126
    bne t0, t1, fail
    mul t0, s0, s1
    addi t0, zero, 5
    add t1, t0, t0
    li t2, 10
    bne t1, t2, fail
    mul zero, s0, s1
    mul t1, zero, s1
    bnez t1, fail

    # WB -> EX on each source, signed and unsigned loads, stores and branches.
    lb t0, 0(s2)
    mul t1, t0, s1
    div t2, t1, s1
    li t3, -2
    bne t2, t3, fail
    lbu t0, 3(s2)
    add t1, s1, t0
    li t2, 137
    bne t1, t2, fail
    lh t0, 2(s2)
    sw t0, 4(s2)
    lw t1, 4(s2)
    bne t1, t0, fail
    lhu t0, 2(s2)
    add t2, t0, t0
    li t3, 65538
    bne t2, t3, fail
    # A younger ALU writer must shadow the load.
    lw t0, 0(s2)
    addi t0, zero, 7
    mul t1, t0, s1
    li t2, 63
    bne t1, t2, fail
    addi s3, s3, -1
    bnez s3, loop

    # Miss ahead of MUL, then redirect with another MUL on the wrong path.
    lw t0, 256(s2)
    mul t1, s1, s1
    sw t1, 256(s2)
    lw t2, 256(s2)
    beq t2, t1, taken
    mul t1, s0, s1
    j fail
taken:
    li t3, 81
    bne t1, t3, fail
    li a0, 0
    ebreak
fail:
    li a0, 1
    ebreak
