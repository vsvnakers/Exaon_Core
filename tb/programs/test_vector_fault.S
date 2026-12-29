    # Cross into an unmapped page on element 2. Change the already read
    # words in the handler to distinguish a real restart from a full replay.
    .section .text.init
    .globl _start
_start:
    li a0, 1
    la t0, trap
    csrw mtvec, t0
    la s0, root
    la s1, leaves
    li t0, 0x200000cf
    li t1, 0x800
    add t1, t1, s0
    sw t0, 0(t1)
    srli t0, s1, 2
    ori t0, t0, 1
    sw t0, 1024(s0)
    la t0, page0
    srli t0, t0, 2
    ori t0, t0, 0xc7
    sw t0, 0(s1)
    la s2, page1
    li t0, 11
    sw t0, -8(s2)
    li t0, 22
    sw t0, -4(s2)
    li t0, 33
    sw t0, 0(s2)
    li t0, 44
    sw t0, 4(s2)
    srli t0, s0, 12
    li t1, 0x80000000
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
    li t0, 0xa00
    csrw mstatus, t0
    la t0, supervisor
    csrw mepc, t0
    li s3, 0
    mret
supervisor:
    vsetivli t0, 4, e32, m1, tu, mu
    li a1, 0x40000ff8
    vle32.v v1, (a1)
    li t0, 1
    bne s3, t0, fail
    csrr t0, vstart
    bnez t0, fail
    # Second page is now read-only. Store must restart at the same index.
    vse32.v v1, (a1)
    li t0, 2
    bne s3, t0, fail
    lw t0, -8(s2)
    li t1, 99
    bne t0, t1, fail
    lw t0, 0(s2)
    li t1, 33
    bne t0, t1, fail
    lw t0, 4(s2)
    li t1, 44
    bne t0, t1, fail
    csrr t0, vstart
    bnez t0, fail
    li a0, 0
fail:
    ebreak
    .balign 4
trap:
    csrr t0, mtval
    li t1, 0x40001000
    bne t0, t1, fail
    csrr t0, vstart
    li t1, 2
    bne t0, t1, fail
    csrr t0, mcause
    srli t2, s2, 2
    bnez s3, store_trap
    li t1, 13
    bne t0, t1, fail
    sw zero, -8(s2)
    sw zero, -4(s2)
    ori t2, t2, 0x43
    j resume
store_trap:
    li t1, 15
    bne t0, t1, fail
    lw t0, -8(s2)
    li t1, 11
    bne t0, t1, fail
    lw t0, -4(s2)
    li t1, 22
    bne t0, t1, fail
    li t0, 99
    sw t0, -8(s2)
    sw zero, 0(s2)
    sw zero, 4(s2)
    ori t2, t2, 0xc7
resume:
    sw t2, 4(s1)
    sfence.vma
    addi s3, s3, 1
    mret
    .bss
    .balign 4096
root: .zero 4096
leaves: .zero 4096
page0: .zero 4096
page1: .zero 4096
