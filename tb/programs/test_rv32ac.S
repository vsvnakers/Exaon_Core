    .section .text.init
    .globl _start
_start:
    # ------------------------------------------------------------------
    # RV32A (LR.W / SC.W / AMO*.W) + RV32C (16-bit & word-spanning 32-bit)
    # Verified instruction-by-instruction by Golden ISS DiffTest
    # ------------------------------------------------------------------
    li   sp, 0x8000fff0
    la   t0, ac_trap
    csrw mtvec, t0

    # 1) LR.W / SC.W success & failure cases
    li   t6, 1
    la   s0, amo_mem
    li   t0, 0x11223344
    sw   t0, 0(s0)

    lr.w t1, (s0)
    bne  t1, t0, fail
    li   t2, 0x55667788
    sc.w t3, t2, (s0)           # must succeed -> t3 = 0
    bne  t3, zero, fail
    lw   t4, 0(s0)
    bne  t4, t2, fail

    # Second SC.W without LR.W must fail -> t3 = 1, memory unchanged
    li   t5, 0xdeadbeef
    sc.w t3, t5, (s0)
    li   t1, 1
    bne  t3, t1, fail
    lw   t4, 0(s0)
    bne  t4, t2, fail

    # Intervening store to reserved address cancels reservation
    lr.w t1, (s0)
    sw   t0, 0(s0)
    sc.w t3, t5, (s0)           # must fail -> t3 = 1
    li   t1, 1
    bne  t3, t1, fail
    lw   t4, 0(s0)
    bne  t4, t0, fail

    # 2) All 9 AMO*.W instructions (cache-hit & cache-miss paths)
    li   t6, 2
    li   t0, 100
    sw   t0, 4(s0)
    li   t1, 25
    amoadd.w  t2, t1, (s0)      # on 0(s0): 0x11223344 + 25
    li   t3, 0x11223344
    bne  t2, t3, fail
    addi t3, t3, 25
    lw   t4, 0(s0)
    bne  t4, t3, fail

    addi s1, s0, 4
    li   t1, 0x12340000
    amoswap.w t2, t1, (s1)      # old=100, new=0x12340000
    li   t3, 100
    bne  t2, t3, fail
    li   t1, 0x00005678
    amoor.w   t2, t1, (s1)      # old=0x12340000, new=0x12345678
    li   t1, 0x00ff00ff
    amoand.w  t2, t1, (s1)      # old=0x12345678, new=0x00340078
    li   t3, 0x12345678
    bne  t2, t3, fail
    li   t1, 0x00ff0000
    amoxor.w  t2, t1, (s1)      # old=0x00340078, new=0x00cb0078
    lw   t4, 0(s1)
    li   t3, 0x00cb0078
    bne  t4, t3, fail

    # Signed vs Unsigned MIN/MAX
    li   t0, -10
    sw   t0, 8(s0)
    addi s2, s0, 8
    li   t1, 5
    amomin.w  t2, t1, (s2)      # min(-10, 5) = -10
    lw   t4, 0(s2)
    bne  t4, t0, fail
    amomax.w  t2, t1, (s2)      # max(-10, 5) = 5
    lw   t4, 0(s2)
    bne  t4, t1, fail
    li   t0, -10
    amominu.w t2, t0, (s2)      # minu(5, 0xfffffff6) = 5
    lw   t4, 0(s2)
    bne  t4, t1, fail
    amomaxu.w t2, t0, (s2)      # maxu(5, 0xfffffff6) = 0xfffffff6
    lw   t4, 0(s2)
    bne  t4, t0, fail

    # 3) Misaligned LR.W (mcause=4) & AMOADD.W (mcause=6)
    li   t6, 3
    addi s3, s0, 2
    li   s4, 0
    lr.w t0, (s3)
    li   t1, 4
    bne  s4, t1, fail
    li   s4, 0
    amoadd.w t0, t1, (s3)
    li   t1, 6
    bne  s4, t1, fail

    # 4) Explicit RV32C compressed + word-spanning 32-bit instructions (PC % 4 == 2)
    li   t6, 4
    .option push
    .option rvc
    .balign 4
    c.li   a1, 10               # PC+0 (2B) -> next PC is halfword-aligned (+2)!
    .option norvc
    addi   a2, a1, 32           # PC+2 (4B word-spanning!) a2 = 42
    mul    a3, a1, a2           # PC+6 (4B word-spanning!) a3 = 420
    .option rvc
    c.addi a2, -2               # PC+10 (2B) a2 = 40
    c.slli a2, 1                # PC+12 (2B) a2 = 80
    c.srli a2, 2                # PC+14 (2B) a2 = 20
    c.sub  a3, a2               # PC+16 (2B) a3 = 400
    c.jal  rvc_leaf             # PC+18 (2B) -> link PC+20!
    li     t0, 407
    bne    a3, t0, fail

    # Stack C.ADDI16SP / C.SWSP / C.LWSP / C.ADDI4SPN
    c.addi16sp sp, -16
    c.swsp     a3, 4(sp)
    c.addi4spn a4, sp, 4
    c.lw       a5, 0(a4)
    c.lwsp     a1, 4(sp)
    c.addi16sp sp, 16
    bne    a5, t0, fail
    bne    a1, t0, fail

    # C.BEQZ / C.BNEZ / C.J / C.MV / C.ADD / C.ANDI / C.XOR / C.OR / C.AND
    c.li   a1, 0
    c.bnez a1, fail
    c.beqz a1, rvc_br_ok
    c.j    fail
rvc_br_ok:
    c.li   a1, 15
    c.andi a1, 6                # 6
    c.mv   a2, a1               # 6
    c.add  a2, a1               # 12
    c.or   a2, a1               # 14
    c.xor  a2, a1               # 8
    li     t0, 8
    bne    a2, t0, fail
    .option pop

    li   a0, 0
    ebreak

fail:
    mv   a0, t6
    ebreak

    .option push
    .option rvc
    .balign 2
rvc_leaf:
    c.addi a3, 7
    c.jr   ra
    .option pop

    .balign 4
ac_trap:
    csrr s4, mcause
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret

    .section .data
    .balign 64
amo_mem:
    .space 64
