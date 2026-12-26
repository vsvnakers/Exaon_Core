    .section .text.init
    .globl _start
_start:
    la   t0, trap_handler
    csrw mtvec, t0

    # ------------------------------------------------------------------
    # Test 1: ECALL (mcause = 11, mtval = 0)
    # ------------------------------------------------------------------
    li   t6, 1
    li   s0, 0
    li   s5, 0x1234
ecall_site:
    ecall
    addi s5, s5, 1          # skipped until mret resumes here
    li   t0, 11
    bne  s1, t0, fail
    la   t0, ecall_site
    bne  s2, t0, fail
    bne  s3, zero, fail
    li   t0, 0x1235
    bne  s5, t0, fail

    # ------------------------------------------------------------------
    # Test 2: Illegal instruction encoding (mcause = 2, mtval = inst)
    # ------------------------------------------------------------------
    li   t6, 2
    li   s5, 0xaa
illegal_site:
    .word 0xffffffff
    li   s5, 0xbb           # executes after trap skips 4 bytes
    li   t0, 2
    bne  s1, t0, fail
    la   t0, illegal_site
    bne  s2, t0, fail
    li   t0, 0xffffffff
    bne  s3, t0, fail
    li   t0, 0xbb
    bne  s5, t0, fail

    # ------------------------------------------------------------------
    # Test 3: Unknown CSR access (mcause = 2)
    # ------------------------------------------------------------------
    li   t6, 3
unk_csr_site:
    .word 0x3ff022f3        # csrr t0, 0x3ff
    li   t0, 2
    bne  s1, t0, fail
    la   t0, unk_csr_site
    bne  s2, t0, fail

    # ------------------------------------------------------------------
    # Test 4: Read-only CSR write traps, read succeeds
    # ------------------------------------------------------------------
    li   t6, 4
    li   s1, 0
    csrr t0, mvendorid      # read must not trap
    bne  s1, zero, fail

    li   t1, 1
ro_csr_site:
    csrw mvendorid, t1      # write must trap with mcause = 2
    li   t0, 2
    bne  s1, t0, fail
    la   t0, ro_csr_site
    bne  s2, t0, fail

    # ------------------------------------------------------------------
    # Test 5: Misaligned halfword load (mcause = 4, mtval = addr)
    # ------------------------------------------------------------------
    li   t6, 5
    la   s4, data_buf
    addi s4, s4, 1
mis_lh_site:
    lh   t0, 0(s4)
    li   t0, 4
    bne  s1, t0, fail
    la   t0, mis_lh_site
    bne  s2, t0, fail
    bne  s3, s4, fail

    # ------------------------------------------------------------------
    # Test 6: Misaligned word load (mcause = 4, mtval = addr)
    # ------------------------------------------------------------------
    li   t6, 6
    la   s4, data_buf
    addi s4, s4, 2
mis_lw_site:
    lw   t0, 0(s4)
    li   t0, 4
    bne  s1, t0, fail
    la   t0, mis_lw_site
    bne  s2, t0, fail
    bne  s3, s4, fail

    # ------------------------------------------------------------------
    # Test 7: Misaligned word store (mcause = 6, mtval = addr)
    # ------------------------------------------------------------------
    li   t6, 7
    la   s4, data_buf
    addi s4, s4, 2
    li   t1, 0xdeadbeef
mis_sw_site:
    sw   t1, 0(s4)
    li   t0, 6
    bne  s1, t0, fail
    la   t0, mis_sw_site
    bne  s2, t0, fail
    bne  s3, s4, fail

    # ------------------------------------------------------------------
    # Test 8: Illegal 16-bit RVC instruction (mcause = 2, mtval = 0x0000)
    # ------------------------------------------------------------------
    li   t6, 8
    .balign 2
ill_rvc_site:
    .hword 0x0000
    li   t0, 2
    bne  s1, t0, fail
    la   t0, ill_rvc_site
    bne  s2, t0, fail
    bne  s3, zero, fail

    li   a0, 0
    ebreak

fail:
    mv   a0, t6
    ebreak

    .balign 4
trap_handler:
    csrr s1, mcause
    csrr s2, mepc
    csrr s3, mtval
    lhu  t0, 0(s2)
    andi t0, t0, 3
    li   t1, 3
    beq  t0, t1, trap_skip4
    addi t0, s2, 2
    j    trap_done
trap_skip4:
    addi t0, s2, 4
trap_done:
    csrw mepc, t0
    mret

    .section .data
    .balign 16
data_buf:
    .word 0x11223344, 0x55667788
