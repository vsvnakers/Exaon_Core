.section .text
.globl _start
_start:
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
