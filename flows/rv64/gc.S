.section .text
.globl _start
_start:
    la sp,stack_top
    la t0,off
    csrw mtvec,t0
    # FS=Off must trap without updating the FP register file.
    fmv.d.x fa0,zero
    j fail
.balign 4
off:
    csrr t0,mcause
    li t1,2
    bne t0,t1,fail
    la t0,fail
    csrw mtvec,t0
    li t0,0x6000
    csrs mstatus,t0
    csrw fcsr,zero
    li a0,7
    fcvt.d.w fa0,a0
    li a0,2
    fcvt.d.w fa1,a0
    call polynomial
    fcvt.w.d t0,fa0
    li t1,16
    bne t0,t1,fail
    fdiv.d fa1,fa0,fa1
    fcvt.w.d t0,fa1
    li t1,8
    bne t0,t1,fail
    fmv.d.x f0,zero
    fdiv.d fa1,fa0,f0
    csrr t0,fflags
    li t1,8
    bne t0,t1,fail
    csrr t0,sstatus
    bgez t0,fail
    li t0,1
    j finish
.balign 4
fail:
    li t0,3
finish:
    la t1,tohost
    sd t0,0(t1)
    j finish
.section .bss
.balign 16
tohost: .space 8
.space 4096
stack_top:
