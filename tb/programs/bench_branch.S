    .section .text.init
    .globl _start
_start:
    # Microbenchmark: tight loops, nested calls/returns (RAS), and conditional branches
    li   sp, 0x8000fff0
    li   s0, 0              # checksum accumulator

    # 1) Tight inner/outer loop with predictable backward branches + occasional branch
    li   t0, 64
outer_loop:
    li   t1, 16
inner_loop:
    andi t2, t1, 3
    beq  t2, zero, skip_add
    add  s0, s0, t1
skip_add:
    addi t1, t1, -1
    bne  t1, zero, inner_loop
    addi t0, t0, -1
    bne  t0, zero, outer_loop

    # 2) Nested function calls (stresses JAL / RET RAS prediction)
    li   s1, 32
call_loop:
    mv   a0, s1
    jal  ra, fn_level1
    add  s0, s0, a0
    addi s1, s1, -1
    bne  s1, zero, call_loop

    # Expected:
    # inner_loop: for t1=16..1, non-mult-of-4 sum = (1..16) - (4+8+12+16) = 136 - 40 = 96
    # 64 * 96 = 6144
    # fn_level1(x) = ((x + 3) ^ 5) + fn_level2(x) where fn_level2(x) = (x << 1) + 7
    # Verify checksum against independently computed value in C/register loop?
    # Better: compute exact reference via a simple branchless check or known constant:
    # sum_{x=1..32} (2x + 7) = 32*33 + 32*7 = 1056 + 224 = 1280
    # Wait: let's make fn_level1 linear: fn_level1(x) = fn_level2(x) + 3, fn_level2(x) = (x << 1) + 1
    # Then fn_level1(x) = 2x + 4, sum_{1..32} = 1056 + 128 = 1184
    # Total expected s0 = 6144 + 1184 = 7328
    li   t3, 7328
    bne  s0, t3, fail

    li   a0, 0
    ebreak

fail:
    li   a0, 1
    ebreak

    .balign 4
fn_level1:
    addi sp, sp, -8
    sw   ra, 0(sp)
    jal  ra, fn_level2
    addi a0, a0, 3
    lw   ra, 0(sp)
    addi sp, sp, 8
    ret

    .balign 4
fn_level2:
    slli a0, a0, 1
    addi a0, a0, 1
    ret
