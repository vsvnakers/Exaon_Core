    .section .text.init
    .globl _start
_start:
    li t0, 0x200
    csrs mstatus, t0
    la t0, fail
    csrw mtvec, t0
    la a1, src
    la a2, dst

    # Cover the maximum element index, scalar consumers and a late restart.
    li a0, 1
    vsetvli t0, zero, e8, m8, tu, mu
    li t1, 128
    bne t0, t1, fail
    vid.v v8
    vmv.v.i v16, -1
    li t0, 111
    csrw vstart, t0
    vadd.vi v16, v8, 1
    vse8.v v16, (a2)
    lbu t0, 110(a2)
    li t1, 255
    bne t0, t1, fail
    lbu t0, 127(a2)
    li t1, 128
    bne t0, t1, fail
    vmseq.vi v0, v16, -1
    vcpop.m t0, v0
    li t1, 111
    bne t0, t1, fail
    vmnot.m v1, v0
    vfirst.m t0, v1
    bne t0, t1, fail
    vcompress.vm v24, v8, v1
    vmv.x.s t0, v24
    bne t0, t1, fail

    # Interleaved load and strided store. The stride is a GPR dependency.
    li a0, 2
    vsetivli zero, 8, e16, m1, tu, mu
    vlseg2e16.v v2, (a1)
    li t1, 4
    vsse16.v v3, (a2), t1
    addi a3, a2, 2
    vsse16.v v2, (a3), t1
    lw t0, 28(a2)
    li t1, 0x000e000f
    bne t0, t1, fail
    vlseg2e16.v v4, (a2)
    vsseg2e16.v v4, (a2)
    vlse16.v v6, (a3), zero
    vmv.x.s t0, v6
    bnez t0, fail

    # EEW differs from SEW, then indexed accesses with 8-bit offsets.
    li a0, 3
    vsetivli zero, 8, e8, m1, tu, mu
    vid.v v1
    vsll.vi v1, v1, 1
    vle16.v v8, (a1)
    vsetivli zero, 8, e16, m1, tu, mu
    vluxei8.v v2, (a1), v1
    vmsne.vv v0, v2, v8
    vcpop.m t0, v0
    bnez t0, fail
    vsoxei8.v v2, (a2), v1
    lhu t0, 14(a2)
    li t1, 7
    bne t0, t1, fail
    vloxei8.v v3, (a2), v1
    vsuxei8.v v3, (a2), v1
    vmsltu.vx v0, v3, t1
    vsm.v v0, (a2)
    lbu t0, 0(a2)
    li t1, 127
    bne t0, t1, fail
    vlm.v v5, (a2)
    vcpop.m t0, v5
    li t1, 7
    bne t0, t1, fail

    # Whole registers ignore vl, including zero. Check all four words.
    li a0, 4
    vsetivli zero, 0, e32, m1, tu, mu
    vl2re32.v v8, (a1)
    vmv2r.v v10, v8
    vs2r.v v10, (a2)
    li t0, 28
1:  add t1, a1, t0
    lw t2, 0(t1)
    add t1, a2, t0
    lw t3, 0(t1)
    bne t2, t3, fail
    addi t0, t0, -4
    bgez t0, 1b
    vmv.x.s t0, v10
    li t1, 0x10000
    bne t0, t1, fail

    li a0, 5
    vsetivli zero, 4, e32, m1, tu, mu
    li t0, 0x80000000
    vmv.v.x v2, t0
    vdiv.vx v3, v2, zero
    vmv.x.s t1, v3
    addi t1, t1, 1
    bnez t1, fail
    li t2, -1
    vdiv.vx v3, v2, t2
    vmv.x.s t1, v3
    bne t0, t1, fail
    vrem.vx v3, v2, t2
    vmv.x.s t1, v3
    bnez t1, fail
    li a0, 0
fail:
    ebreak
    .data
    .balign 16
src: .half 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
dst: .zero 128
