.section .text.init
.globl _start
_start:
    li sp, 0x803ffff0
    la t0, trap
    .option arch,+zicsr
    csrw mtvec, t0
    li a0,0
    li a1,0
    call main
    call finish
trap:
    li t0,0x40000000
    csrr t1, mepc
    sw t1,12(t0)
    csrr t1, mcause
    addi t1,t1,100
    sw t1,0(t0)
1:  j 1b
