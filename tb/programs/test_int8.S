    # Same signed dot product via standard RVV and optional CUSTOM-0.
    .section .text.init
    .globl _start
_start:
    li a0, 1
    la t0, trap
    csrw mtvec, t0
    li t0, 0x200
    csrs mstatus, t0
    li s0, 0
    la a1, x
    la a2, weights
    la a3, output
    li t0, 16
    li t1, 0
1:  lb t2, 0(a1)
    lb t3, 0(a2)
    mul t2, t2, t3
    add t1, t1, t2
    addi a1, a1, 1
    addi a2, a2, 1
    addi t0, t0, -1
    bnez t0, 1b
    la a1, x
    la a2, weights
    vsetivli zero, 16, e8, m1, tu, mu
    vle8.v v2, (a1)
    vle8.v v3, (a2)
    vwmul.vv v4, v2, v3
    vsetivli zero, 4, e32, m1, tu, mu
    vmv.v.i v6, 0
    vsetivli zero, 8, e16, m1, tu, mu
    vwredsum.vs v6, v4, v6
    vwredsum.vs v6, v5, v6
    vsetivli zero, 4, e32, m1, tu, mu
    vse32.v v6, (a3)
    lw t0, 0(a3)
    bne t0, t1, fail

    li a0, 2
    vmv.v.i v4, 0
    # vd=v4, vs2=v2, vs1=v3, vm=1, opcode CUSTOM-0.
    .word 0x0221820b
#ifdef EXN_DP4A
    bnez s0, fail
    vmv.v.i v6, 0
    vredsum.vs v6, v4, v6
    vse32.v v6, (a3)
    lw t0, 0(a3)
    bne t0, t1, fail
#else
    li t0, 1
    bne t0, s0, fail
#endif

    li a0, 3
    vsext.vf4 v7, v2
    vse32.v v7, (a3)
    lw t0, 0(a3)
    li t1, -128
    bne t0, t1, fail
    vzext.vf4 v7, v2
    vse32.v v7, (a3)
    lw t0, 0(a3)
    li t1, 128
    bne t0, t1, fail

    # Fractional LMUL keeps the widened group in a single register.
    li a0, 4
    vsetivli zero, 4, e32, m1, tu, mu
    vmv.v.i v8, 5
    vsetivli t0, 8, e16, mf2, tu, mu
    li t1, 4
    bne t0, t1, fail
    vmv.v.i v10, -7
    vwmacc.vv v8, v10, v10
    vsetivli zero, 4, e32, m1, tu, mu
    vse32.v v8, (a3)
    lw t0, 12(a3)
    li t1, 54
    bne t0, t1, fail

    li a0, 5
    li t0, 1000
    vsetivli zero, 8, e16, m1, tu, mu
    vmv.v.x v10, t0
    vmv.v.i v11, 5
    vsetivli zero, 16, e8, m1, tu, mu
    csrwi vcsr, 2                 # RNE, clear saturation
    vnclip.wi v12, v10, 1
    vse8.v v12, (a3)
    lbu t0, 0(a3)
    li t1, 127
    bne t0, t1, fail
    lbu t0, 8(a3)
    li t1, 2
    bne t0, t1, fail
    vssra.vi v12, v12, 1
    csrr t0, vcsr
    li t1, 3
    bne t0, t1, fail
    csrwi vxsat, 0
    csrr t0, vxrm
    li t1, 1
    bne t0, t1, fail
    csrwi vxrm, 3
    csrr t0, vcsr
    li t1, 6
    bne t0, t1, fail

    # Reserved group encodings must not silently corrupt a register.
    li a0, 6
    li s0, 0
    .word 0xee21a2d7             # vwmul.vv with odd vd
    .word 0xee21a157             # vd overlaps vs2 at low half
    csrwi vstart, 1
    vredsum.vs v4, v2, v3
    csrwi vstart, 0
    li t0, 3
    bne t0, s0, fail
    li a0, 0
fail:
    ebreak
    .balign 4
trap:
    csrr t4, mcause
    li t5, 2
    bne t4, t5, fail
    addi s0, s0, 1
    csrr t4, mepc
    addi t4, t4, 4
    csrw mepc, t4
    mret
    .data
    .balign 16
x: .byte -128,127,-3,4,6,-9,-10,5,127,-4,8,9,-127,1,2,-3
weights: .byte -128,127,12,9,1,7,-127,1,9,8,-1,7,-128,9,4,2
output: .zero 16
