    .section .text.init
    .globl _start
_start:
    # ------------------------------------------------------------------
    # M -> S -> U Privilege Transition, Trap Delegation, SBI-style ECALL,
    # S-mode Timer Interrupt Injection (mip.STIP), and Counter Gating
    # ------------------------------------------------------------------
    li   t6, 1
    la   t0, m_trap_handler
    csrw mtvec, t0

    # Probe PMP CSRs (just like official RustSBI)
    li   t0, 0x3fffffff
    csrw pmpaddr0, t0
    li   t1, 0x1f
    csrw pmpcfg0, t1
    csrr t2, pmpaddr0
    bne  t2, t0, fail
    csrr t2, pmpcfg0
    bne  t2, t1, fail

    # Delegate U-ecall (8), illegal inst (2), page faults (12/13/15) -> S-mode
    # Keep S-ecall (9) in M-mode (SBI call!)
    li   t0, 0xb104             # bits 2, 8, 12, 13, 15
    csrw medeleg, t0
    # Delegate SSIP(1), STIP(5), SEIP(9) -> S-mode
    li   t0, 0x0222
    csrw mideleg, t0

    # Enable cycle/time/instret for S & U modes
    li   t0, 7
    csrw mcounteren, t0
    csrw scounteren, t0

    # Setup S-mode trap vector & drop M -> S via MRET
    la   t0, s_trap_handler
    csrw stvec, t0

    csrr t0, mstatus
    li   t1, ~0x1800
    and  t0, t0, t1
    li   t1, 0x0800             # MPP = S (01)
    or   t0, t0, t1
    csrw mstatus, t0

    la   t0, s_mode_entry
    csrw mepc, t0
    mret

    .balign 4
s_mode_entry:
    # Now running in S-mode!
    li   t6, 2
    li   t0, 0x12345678
    csrw sscratch, t0
    csrr t1, sscratch
    bne  t1, t0, fail

    # Test S-mode SBI call (ecall -> mcause=9 in M-mode, returns a0=0x534249)
    li   a7, 0x10               # SBI Base Extension ID
    li   a0, 0
    ecall
    li   t0, 0x00534249
    bne  a0, t0, fail

    # Test M-mode injecting STIP -> delegated S-mode timer interrupt (scause=0x80000005)
    li   t6, 3
    li   s1, 0                  # s_irq_seen = 0
    li   t0, 0x20               # SIE.STIE
    csrs sie, t0
    li   t0, 0x02               # SSTATUS.SIE
    csrs sstatus, t0

    # Ask M-mode (SBI call a7=0x54494d45) to set mip.STIP!
    li   a7, 0x54494d45
    ecall

    # S-mode timer interrupt must fire right after returning to S-mode!
    nop
    nop
    li   t0, 0x80000005
    bne  s1, t0, fail

    # Disable S-mode interrupts, drop S -> U via SRET!
    li   t6, 4
    li   t0, 0x02
    csrc sstatus, t0
    li   t0, 0x100              # clear SPP (U-mode = 0)
    csrc sstatus, t0
    la   t0, u_mode_entry
    csrw sepc, t0
    sret

    .balign 4
u_mode_entry:
    # Now running in U-mode!
    li   t6, 5
    # Verify U-mode can read cycle/time/instret (mcounteren=7, scounteren=7)
    rdcycle  t0
    rdtime   t1
    rdinstret t2

    # U-mode illegal CSR access (sstatus) must delegate to S-mode (scause=2)
    li   s2, 0
    csrr t0, sstatus
    li   t1, 2
    bne  s2, t1, fail

    # U-mode ECALL must delegate to S-mode (scause=8), which then completes test!
    li   a0, 0x77
    ecall
    j    fail

    .balign 4
s_trap_handler:
    csrr t0, scause
    li   t1, 0x80000005         # S-mode timer interrupt
    beq  t0, t1, s_handle_stip
    li   t1, 2                  # Illegal instruction from U-mode
    beq  t0, t1, s_handle_ill
    li   t1, 8                  # U-mode ECALL -> finish via M-mode SBI shutdown!
    beq  t0, t1, s_handle_uecall
    j    fail

s_handle_stip:
    mv   s1, t0
    # Clear STIE so we don't re-enter immediately
    li   t1, 0x20
    csrc sie, t1
    sret

s_handle_ill:
    mv   s2, t0
    csrr t1, sepc
    addi t1, t1, 4
    csrw sepc, t1
    sret

s_handle_uecall:
    li   t1, 0x77
    bne  a0, t1, fail
    # Call M-mode to exit cleanly (a7=0x53525354 SRST)
    li   a7, 0x53525354
    ecall
    j    fail

    .balign 4
m_trap_handler:
    csrr t0, mcause
    li   t1, 9                  # S-mode ECALL (SBI)
    bne  t0, t1, fail
    csrr t2, mepc
    addi t2, t2, 4
    csrw mepc, t2

    li   t1, 0x10
    beq  a7, t1, sbi_base
    li   t1, 0x54494d45
    beq  a7, t1, sbi_set_stip
    li   t1, 0x53525354
    beq  a7, t1, sbi_pass_exit
    j    fail

sbi_base:
    li   a0, 0x00534249
    mret

sbi_set_stip:
    li   t1, 0x20               # mip.STIP
    csrs mip, t1
    mret

sbi_pass_exit:
    li   a0, 0
    ebreak

fail:
    mv   a0, t6
    ebreak
