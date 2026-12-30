.section .text.init
.globl _start
_start:
    la sp, stack_top
    # Directed corner cases, including RV64-only compressed encodings.
    li t0, -1
    li t1, 1
    slli t1, t1, 31
    divw t2, t1, t0
    neg t3, t1
    bne t2, t3, fail
    remw t2, t1, t0
    bnez t2, fail
#ifdef __riscv_compressed
    .option push
    .option rvc
    addi sp, sp, -512
    li s0, 1
    c.slli s0, 63
    c.sdsp s0, 504(sp)
    c.ldsp s1, 504(sp)
    bne s0, s1, fail
    c.srai s1, 63
    bne s1, t0, fail
    c.srli s0, 63
    c.addiw s0, -2
    c.subw s0, s1
    bnez s0, fail
    c.addw s0, s1
    mv a0, sp
    c.sd s0, 248(a0)
    c.ld a1, 248(a0)
    bne a1, t0, fail
    addi sp, sp, 512
    .option pop
#endif
    call run
    # QEMU writes the signature to stdout. RTL stops at the first ECALL.
    li a0, 1
    la a1, signature
    li a2, 16384
    li a7, 64
    ecall
    li a0, 0
    li a7, 93
    ecall
fail:
    ebreak
