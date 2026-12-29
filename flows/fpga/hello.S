    # Link at the CPU reset vector. Only DDR and UART are required.
    .section .text.init
    .globl _start
_start:
    li s0, 0x10000000
    la s1, message
next:
    lbu a0, 0(s1)
    beqz a0, echo
    addi s1, s1, 1
    jal ra, putch
    j next
echo:
    lbu t0, 5(s0)
    andi t0, t0, 1
    beqz t0, echo
    lbu a0, 0(s0)
    jal ra, putch
    j echo
putch:
    lbu t0, 5(s0)
    andi t0, t0, 32
    beqz t0, putch
    sb a0, 0(s0)
    ret
    .section .rodata
message:
    .asciz "EXAON\r\n"
