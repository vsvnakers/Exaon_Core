    .section .text.init
    .globl _start
_start:
    # ------------------------------------------------------------------
    # Test 1: ALU, shifts, comparisons, RAW forwarding, x0 immutability
    # ------------------------------------------------------------------
    li   t6, 1
    li   t0, 0x12345678
    addi x0, t0, 1
    bne  x0, zero, fail

    li   t1, 10
    addi t2, t1, 5          # EX->ID forward: t2 = 15
    add  t3, t2, t1         # EX->ID + MEM->ID forward: t3 = 25
    sub  t4, t3, t2         # t4 = 10
    bne  t4, t1, fail

    slli t4, t1, 4          # 160
    srli t4, t4, 2          # 40
    li   t5, -16
    srai t5, t5, 2          # -4
    add  t4, t4, t5         # 36
    li   t5, 36
    bne  t4, t5, fail

    li   t0, -1
    li   t1, 1
    slt  t2, t0, t1         # 1
    sltu t3, t0, t1         # 0
    li   t4, 1
    bne  t2, t4, fail
    bne  t3, zero, fail

    # ------------------------------------------------------------------
    # Test 2: Sub-word stores/loads & load-use stall forwarding
    # ------------------------------------------------------------------
    li   t6, 2
    la   s0, scratch_mem
    li   t0, 0x89abcdef
    sw   t0, 0(s0)
    lw   t1, 0(s0)          # load-use stall on t1
    bne  t1, t0, fail

    lb   t1, 0(s0)          # 0xffffffef
    li   t2, 0xffffffef
    bne  t1, t2, fail
    lbu  t1, 0(s0)          # 0x000000ef
    li   t2, 0x000000ef
    bne  t1, t2, fail

    lh   t1, 2(s0)          # 0xffff89ab
    li   t2, 0xffff89ab
    bne  t1, t2, fail
    lhu  t1, 2(s0)          # 0x000089ab
    li   t2, 0x000089ab
    bne  t1, t2, fail

    li   t3, 0x55
    sb   t3, 1(s0)
    li   t4, 0x1234
    sh   t4, 2(s0)
    lw   t1, 0(s0)
    li   t2, 0x123455ef
    bne  t1, t2, fail

    # ------------------------------------------------------------------
    # Test 3: Branches, JAL, JALR (LSB cleared)
    # ------------------------------------------------------------------
    li   t6, 3
    li   t0, -5
    li   t1, 3
    bge  t0, t1, fail
    bltu t0, t1, fail
    bgeu t1, t0, fail
    blt  t1, t0, fail

    jal  ra, func_add
    li   t2, 42
    bne  a0, t2, fail

    la   t0, jalr_target
    ori  t0, t0, 1          # unaligned LSB must be cleared by JALR
    jalr ra, t0, 0
    j    fail
jalr_target:
    li   t1, 7
    bne  a0, t2, fail

    # ------------------------------------------------------------------
    # Test 4: RV32M (MUL/MULH/MULHSU/MULHU/DIV/DIVU/REM/REMU + corners)
    # ------------------------------------------------------------------
    li   t6, 4
    li   t0, -7
    li   t1, 9
    mul    t2, t0, t1       # -63
    li   t3, -63
    bne  t2, t3, fail

    mulh   t2, t0, t1       # -1
    li   t3, -1
    bne  t2, t3, fail

    li   t0, 0x80000000
    li   t1, 2
    mulhu  t2, t0, t1       # 1
    li   t3, 1
    bne  t2, t3, fail
    mulhsu t2, t0, t1       # -1
    li   t3, -1
    bne  t2, t3, fail

    # Division normal, divide-by-zero, and INT_MIN / -1 overflow
    li   t0, -100
    li   t1, 7
    div  t2, t0, t1         # -14
    rem  t3, t0, t1         # -2
    li   t4, -14
    bne  t2, t4, fail
    li   t4, -2
    bne  t3, t4, fail

    divu t2, t0, zero       # 0xffffffff
    remu t3, t0, zero       # t0
    li   t4, -1
    bne  t2, t4, fail
    bne  t3, t0, fail

    li   t0, 0x80000000
    li   t1, -1
    div  t2, t0, t1         # 0x80000000
    rem  t3, t0, t1         # 0
    bne  t2, t0, fail
    bne  t3, zero, fail

    # ------------------------------------------------------------------
    # Test 5: Self-modifying code + FENCE.I I-cache coherence
    # ------------------------------------------------------------------
    li   t6, 5
    jal  ra, smc_slot
    li   t2, 11
    bne  a0, t2, fail

    la   s1, smc_slot
    li   t0, 0x06300513     # addi a0, x0, 99
    sw   t0, 0(s1)
    fence.i
    jal  ra, smc_slot
    li   t2, 99
    bne  a0, t2, fail

    # ------------------------------------------------------------------
    # Test 6: CSR & CLINT Machine Timer Interrupt
    # ------------------------------------------------------------------
    li   t6, 6
    li   t0, 0xdeadbeef
    csrw mscratch, t0
    csrr t1, mscratch
    bne  t1, t0, fail

    la   t0, timer_trap
    csrw mtvec, t0
    li   s2, 0              # irq_seen = 0

    # Program CLINT mtimecmp = mtime + 40
    li   s3, 0x02000000
    li   t1, 0xbff8
    add  t1, s3, t1
    lw   t2, 0(t1)          # mtime_lo
    addi t2, t2, 40
    li   t3, 0x4000
    add  t3, s3, t3
    sw   zero, 4(t3)        # mtimecmp_hi = 0
    sw   t2, 0(t3)          # mtimecmp_lo = mtime_lo + 40

    li   t0, 0x80           # MIE.MTIE
    csrs mie, t0
    li   t0, 0x08           # MSTATUS.MIE
    csrs mstatus, t0

    li   t4, 500
wait_irq:
    bne  s2, zero, irq_ok
    addi t4, t4, -1
    bne  t4, zero, wait_irq
    j    fail

irq_ok:
    li   t0, 0x80000007
    bne  s4, t0, fail

    # All tests passed
    li   a0, 0
    ebreak

fail:
    mv   a0, t6
    ebreak

func_add:
    li   a0, 42
    ret

    .option push
    .option norvc
    .balign 4
smc_slot:
    addi a0, x0, 11
    ret
    .option pop

    .balign 4
timer_trap:
    csrr s4, mcause
    li   t0, 0x02004000
    li   t1, -1
    sw   t1, 4(t0)          # mtimecmp_hi = 0xffffffff
    sw   t1, 0(t0)          # mtimecmp_lo = 0xffffffff
    li   s2, 1
    mret

    .section .data
    .balign 16
scratch_mem:
    .word 0, 0, 0, 0
