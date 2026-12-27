    .section .text.init
    .globl _start
_start:
    fence rw, rw
    fence.i
    # Two dirty lines at the last set for 512 B through 8 KiB L1D.
    li t0, 0x80003ff0
    li t1, 0x80004ff0
    li t2, 123
    li t3, 456
    sw t2, 0(t0)
    sw t3, 0(t1)
    fence rw, rw
    fence rw, rw
    lw t4, 0(t0)
    bne t4, t2, fail
    lw t4, 0(t1)
    bne t4, t3, fail
    sw t3, 0(t0)
    fence.i
    fence.i
    lw t4, 0(t0)
    bne t4, t3, fail
    li a0, 0
    ebreak
fail:
    li a0, 1
    ebreak
