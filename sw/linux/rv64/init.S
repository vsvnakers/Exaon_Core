.section .text
.globl _start
_start:
#ifdef EXN_LP64D
    li t0,7
    fcvt.d.w fa0,t0
    li t0,2
    fcvt.d.w fa1,t0
    call polynomial
    fmv.d fs0,fa0
#endif
    li a0,-100
    la a1,path
    li a2,0
    li a3,0
    li a7,56             # openat
    ecall
    bltz a0,fail
    addi sp,sp,-128
    mv a1,sp
    li a2,128
    li a7,63             # read
    ecall
    blez a0,fail
    mv a2,a0
    li a0,1
    mv a1,sp
    li a7,64
    ecall
    li a0,1
#ifdef EXN_LP64D
    fcvt.w.d t0,fs0
    li t1,16
    bne t0,t1,fail
    la a1,fp_msg
    li a2,17
    li a7,64
    ecall
    li a0,1
#endif
    la a1,msg
    li a2,26
    li a7,64
    ecall
fail:
    li a0,0
    li a1,0
    li a2,0
    li a3,0
    li a4,0
    li a7,73             # ppoll with no fds or timeout
    ecall
    j fail
path: .asciz "/etc/issue"
msg: .ascii "EXAON RV64 USERSPACE PASS\n"
#ifdef EXN_LP64D
fp_msg: .ascii "EXAON LP64D PASS\n"
#endif
