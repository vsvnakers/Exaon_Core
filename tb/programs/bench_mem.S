    .section .text.init
    .globl _start
_start:
    # Microbenchmark & stress test for Data Cache + Write-Back eviction + byte/halfword RMW
    la   s0, buf_a          # 256 words (1024 bytes)
    la   s1, buf_b          # 256 words (1024 bytes), offset to stress cache eviction

    # 1) Initialize buf_a[i] = i*3 + 7 (writes force write-allocate & dirty lines)
    li   t0, 0
    li   t1, 128
init_loop:
    slli t2, t0, 2
    add  t3, s0, t2
    add  t4, t0, t0
    add  t4, t4, t0
    addi t4, t4, 7
    sw   t4, 0(t3)
    addi t0, t0, 1
    blt  t0, t1, init_loop

    # 2) Repeated hot working-set accumulation (should hit heavily in D-Cache)
    li   s2, 0
    li   t5, 8
hot_outer:
    li   t0, 0
    li   t1, 32
hot_inner:
    slli t2, t0, 2
    add  t3, s0, t2
    lw   t4, 0(t3)
    add  s2, s2, t4
    addi t4, t4, 1
    sw   t4, 0(t3)
    addi t0, t0, 1
    blt  t0, t1, hot_inner
    addi t5, t5, -1
    bne  t5, zero, hot_outer

    # 3) Copy buf_a -> buf_b and touch strided lines to force dirty evictions & write-backs
    li   t0, 0
    li   t1, 128
copy_loop:
    slli t2, t0, 2
    add  t3, s0, t2
    add  t4, s1, t2
    lw   t5, 0(t3)
    sw   t5, 0(t4)
    addi t0, t0, 1
    blt  t0, t1, copy_loop

    # 4) Sub-word byte/halfword RMW on buf_b[0..15]
    li   t0, 0
    li   t1, 16
subword_loop:
    slli t2, t0, 2
    add  t3, s1, t2
    lbu  t4, 0(t3)
    addi t4, t4, 5
    sb   t4, 0(t3)
    lhu  t5, 2(t3)
    addi t5, t5, 1
    sh   t5, 2(t3)
    addi t0, t0, 1
    blt  t0, t1, subword_loop

    # 5) FENCE to flush dirty D-Cache lines cleanly to backing RAM, then verify read-back
    fence

    # Verify buf_a[0..127] checksum:
    # Original sum_{i=0..127} (3i + 7) = 3*(127*128/2) + 128*7 = 24384 + 896 = 25280
    # Hot loop incremented buf_a[0..31] by 8 each -> +256 => 25536
    li   s3, 0
    li   t0, 0
    li   t1, 128
chk_a:
    slli t2, t0, 2
    add  t3, s0, t2
    lw   t4, 0(t3)
    add  s3, s3, t4
    addi t0, t0, 1
    blt  t0, t1, chk_a

    li   t6, 25536
    bne  s3, t6, fail

    # Verify hot_outer accumulator s2:
    # Initial sum_{i=0..31} (3i+7) = 3*(31*32/2) + 32*7 = 1488 + 224 = 1712
    # Pass k (k=0..7) sums 1712 + 32*k -> 8*1712 + 32*(0+..+7) = 13696 + 896 = 14592
    li   t6, 14592
    bne  s2, t6, fail

    # Verify buf_b[0] after subword RMW:
    # buf_a[0] = 7 + 8 = 15 (0x0000000f) -> low byte +5 = 0x14, upper half +1 = 0x0001 -> 0x00010014
    lw   t4, 0(s1)
    li   t6, 0x00010014
    bne  t4, t6, fail

    li   a0, 0
    ebreak

fail:
    li   a0, 1
    ebreak

    .section .data
    .balign 64
buf_a:
    .space 1024
    .balign 64
buf_b:
    .space 1024
