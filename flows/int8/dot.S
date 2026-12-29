    # int32_t exn_dot_i8(const int8_t *a, const int8_t *b, uint32_t n)
    # ILP32, EXN_VECTOR + EXN_DP4A, VS enabled. Wrap modulo 2^32.
    # CUSTOM-0 reads two packed words per lane and accumulates into v4.
    .text
    .balign 4
    .globl exn_dot_i8
exn_dot_i8:
    li t0, 0
    or t1, a0, a1
    andi t1, t1, 3
    bnez t1, .Ltail
    li t1, 16
    bltu a2, t1, .Ltail
    vsetivli zero, 4, e32, m1, tu, mu
    vmv.v.i v4, 0
.Lpacked:
    vle32.v v2, (a0)
    vle32.v v3, (a1)
    .word 0x0221820b                # v4 += dot4(v2, v3)
    addi a0, a0, 16
    addi a1, a1, 16
    addi a2, a2, -16
    bgeu a2, t1, .Lpacked
    vmv.v.i v5, 0
    vredsum.vs v5, v4, v5
    addi sp, sp, -16
    vsetivli zero, 1, e32, m1, tu, mu
    vse32.v v5, (sp)
    lw t0, 0(sp)
    addi sp, sp, 16
.Ltail:
    beqz a2, .Ldone
.Lbyte:
    lb t1, 0(a0)
    lb t2, 0(a1)
    mul t1, t1, t2
    addi a0, a0, 1
    addi a1, a1, 1
    addi a2, a2, -1
    add t0, t0, t1
    bnez a2, .Lbyte
.Ldone:
    mv a0, t0
    ret
