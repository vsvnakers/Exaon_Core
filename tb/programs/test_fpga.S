    .section .text.init
    .globl _start
_start:
    li s0, 0x60000000
    li s1, 0x40000000
    li s2, 0x10000000
    li s3, 0x80000400
    li t0, 0x12345678
    sw t0, 0(s3)
    fence
    sw t0, 16(s0)
    lw t1, 16(s0)
    bne t0, t1, fail
    li t0, 0x5a
    sb t0, 7(s1)
    lbu t1, 7(s1)
    bne t0, t1, fail
    # Back-to-back THR writes exercise hardware pacing. RX is looped back.
    sb t0, 0(s2)
    li t1, 0xa5
    sb t1, 0(s2)
    jal ra, receive
    bne a0, t0, fail
    jal ra, receive
    bne a0, t1, fail
    li t2, 0x70000000
    lw t3, 0(t2)       # unmapped, must signal a bus fault and complete
    sw t3, 0(t2)
    li a0, 1
    ebreak
fail:
    li a0, 0
    ebreak
receive:
    lbu a0, 5(s2)
    andi a0, a0, 1
    beqz a0, receive
    lbu a0, 0(s2)
    ret
