    # 256 contiguous bytes, modulo 256. Same buffers for warmup and timing.
    .section .text.init
    .globl _start
_start:
    li t0, 0x200
    csrs mstatus, t0
    vsetivli zero, 16, e8, m1, tu, mu
    la t0, source
    li t1, 256
1:  sb t1, 0(t0)
    addi t0, t0, 1
    addi t1, t1, -1
    bnez t1, 1b
    jal kernel
    rdcycle s6
    jal kernel
    rdcycle s7
    la t0, dest
    li t1, 256
    li a0, 1
2:  lbu t2, 0(t0)
    addi t3, t1, 1
    andi t3, t3, 255
    bne t2, t3, fail
    addi t0, t0, 1
    addi t1, t1, -1
    bnez t1, 2b
    li a0, 0
fail:
    ebreak
    .balign 16
kernel:
    la a1, source
    la a2, dest
    li a3, 16
3:  vle8.v v1, (a1)
    vadd.vi v2, v1, 1
    vse8.v v2, (a2)
    addi a1, a1, 16
    addi a2, a2, 16
    addi a3, a3, -1
    bnez a3, 3b
    ret
    .section .bss
    .balign 32
source: .space 256
dest: .space 256
