    .section .text.init
    .globl _start
_start:
    # Microbenchmark: multiply-accumulate (stresses pipelined multiplier) + div/rem mix
    li   s0, 0              # mul accumulator
    li   s1, 0              # mulh/mulhu/mulhsu accumulator
    li   t0, 1
    li   t1, 129
mul_loop:
    addi t2, t0, 17
    mul    t3, t0, t2
    add    s0, s0, t3
    slli   t4, t0, 24
    mulhu  t5, t4, t2
    add    s1, s1, t5
    sub    t6, zero, t4
    mulh   t5, t6, t2
    add    s1, s1, t5
    mulhsu t5, t6, t2
    add    s1, s1, t5
    addi   t0, t0, 1
    blt    t0, t1, mul_loop

    # Verify s0 = sum_{i=1..128} i*(i+17)
    # sum i^2 = 128*129*257/6 = 707264
    # 17 * sum i = 17 * 128*129/2 = 17 * 8256 = 140352
    # Total = 847616
    li   t3, 847616
    bne  s0, t3, fail

    # Division & remainder loop
    li   s2, 0
    li   t0, 1
    li   t1, 33
div_loop:
    li   t2, 100000
    divu t3, t2, t0
    remu t4, t2, t0
    mul  t5, t3, t0
    add  t5, t5, t4
    bne  t5, t2, fail       # identity: q*d + r == dividend
    add  s2, s2, t3
    addi t0, t0, 1
    blt  t0, t1, div_loop

    # Signed division identity check
    li   t0, -50000
    li   t1, 7
    div  t2, t0, t1
    rem  t3, t0, t1
    mul  t4, t2, t1
    add  t4, t4, t3
    bne  t4, t0, fail

    li   a0, 0
    ebreak

fail:
    li   a0, 1
    ebreak
