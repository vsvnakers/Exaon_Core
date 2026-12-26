    .section .text.init
    .globl _start
_start:
    li   sp, 0x8000fff0
    jal  ra, main
    ebreak
