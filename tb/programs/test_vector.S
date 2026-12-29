    .section .text.init
    .globl _start
_start:
    la t0, trap
    csrw mtvec, t0
    li a0, 1
    li s0, 0
    vsetivli t0, 4, e32, m1, tu, mu   # VS=Off must trap
    li t0, 1
    bne s0, t0, fail
    li t0, 0x200
    csrs mstatus, t0
    li a0, 2
    csrr t0, vlenb
    li t1, 16
    bne t0, t1, fail
    vsetvli t0, zero, e8, m1, tu, mu
    bne t0, t1, fail
    csrr t0, vl
    bne t0, t1, fail
    csrr t0, mstatus
    bgez t0, fail
    la a1, input
    la a2, output
    vle8.v v1, (a1)
    vmv.v.i v3, -1
    vmslt.vi v0, v1, 0
    vadd.vi v3, v1, 1, v0.t
    vse8.v v3, (a2)
    li a0, 3
    li t0, 0
1:  add t1, a1, t0
    lb t2, 0(t1)
    bltz t2, 2f
    li t2, -2
2:  addi t2, t2, 1
    andi t2, t2, 255
    add t1, a2, t0
    lbu t3, 0(t1)
    bne t3, t2, fail
    addi t0, t0, 1
    li t1, 16
    bne t0, t1, 1b

    li a0, 4
    li t1, 8
    li t2, 8
    vsetvl t0, t1, t2
    bne t0, t1, fail
    csrr t0, vtype
    bne t0, t2, fail
    vmv.v.i v4, 7
    vsetivli t0, 5, e16, m1, tu, mu
    li t2, 2
    csrw vstart, t2
    vadd.vi v4, v4, -4
    csrr t2, vstart
    bnez t2, fail
    vsetvli zero, t1, e16, m1, tu, mu
    vse16.v v4, (a2)
    la t0, expected
    li t1, 0
3:  add t2, a2, t1
    lw t3, 0(t2)
    add t2, t0, t1
    lw t4, 0(t2)
    bne t3, t4, fail
    addi t1, t1, 4
    li t2, 16
    bne t1, t2, 3b

    li a0, 5
    vsetivli t0, 0, e32, m1, tu, mu
    bnez t0, fail
    li t1, 1
    vle32.v v2, (t1)  # zero VL ignores misalignment
    vsetivli t0, 4, e32, m2, tu, mu
    bnez t0, fail
    csrr t0, vtype
    li t1, 0x80000000
    bne t0, t1, fail
    vadd.vv v1, v1, v1
    vsetivli t0, 4, e32, m1, tu, mu
    vdiv.vv v2, v1, v1               # unsupported operation
    li t0, 3
    bne s0, t0, fail
    li a0, 0
fail:
    ebreak
    .balign 4
trap:
    csrr t0, mcause
    li t1, 2
    bne t0, t1, fail
    addi s0, s0, 1
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret
    .data
    .balign 16
input: .byte 0,1,127,128,129,254,255,0,255,126,192,4,127,128,30,240
expected: .half 7,7,3,3,3,7,7,7
output: .zero 16
