# Control and contention runs execute the same code before the measured image.
# Boot flags at 0x80a01000: bit 0 enables DMA and bit 1 CPU priority.
.section .text
.globl _start
_start:
    li t0,0x10010000
    li t1,0x81000000
    sw t1,0(t0)
    li t1,0x82000000
    sw t1,4(t0)
    li t1,0x01000000
    sw t1,8(t0)
    li t1,0x80a01000
    lw t1,0(t1)
    srli t2,t1,1
    sw t2,16(t0)
    andi t1,t1,1
    sw t1,12(t0)
    fence.i
    li t0,0x80000000
    jr t0
