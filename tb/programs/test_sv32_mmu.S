    .section .text.init
    .globl _start
_start:
    # ------------------------------------------------------------------
    # Sv32 MMU Test:
    # - 4MB Megapage identity map (0x80000000 -> 0x80000000)
    # - 4MB Megapage high-VA map  (0xc0000000 -> 0x80000000, Linux-style)
    # - 2-level 4KB page table at VA 0x40000000..0x40003fff:
    #     0x40000000 -> phys_page0 (RWX, D=1, A=1, S-mode)
    #     0x40001000 -> phys_page1 (R-only, D=0, A=1, S-mode -> store faults!)
    #     0x40002000 -> phys_page2 (RW, U=1, D=1, A=1 -> SUM enforcement!)
    #     0x40003000 -> initially UNMAPPED -> dynamically mapped into dirty L1D!
    # ------------------------------------------------------------------
    li   t6, 1
    la   t0, m_trap
    csrw mtvec, t0

    # Delegate page faults (12, 13, 15) -> S-mode
    li   t0, 0xb000
    csrw medeleg, t0

    # Build Sv32 root page table (pt_root, 4KB aligned)
    la   s0, pt_root
    la   s1, pt_l0

    # Megapage PTE for PA 0x80000000: PPN = 0x80000 -> (0x80000 << 10) | DAGUXWRV
    # Flags = D(80) | A(40) | X(08) | W(04) | R(02) | V(01) = 0xcf
    li   t0, 0x200000cf
    # VPN[1] for 0x80000000 = 0x200 -> offset 0x200 * 4 = 0x800
    li   t1, 0x800
    add  t2, s0, t1
    sw   t0, 0(t2)
    # VPN[1] for 0xc0000000 = 0x300 -> offset 0x300 * 4 = 0xc00
    li   t1, 0xc00
    add  t2, s0, t1
    sw   t0, 0(t2)

    # Non-leaf PTE at VPN[1] = 0x100 (VA 0x40000000) -> points to pt_l0
    srli t0, s1, 12
    slli t0, t0, 10
    ori  t0, t0, 0x01           # V=1, R=W=X=0 (non-leaf pointer)
    li   t1, 0x400              # 0x100 * 4
    add  t2, s0, t1
    sw   t0, 0(t2)

    # Populate L0 entries in pt_l0:
    # [0] VA 0x40000000 -> phys_page0 (RWX, A=1, D=1 -> 0xcf)
    la   t0, phys_page0
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, 0xcf
    sw   t0, 0(s1)

    # [1] VA 0x40001000 -> phys_page1 (R-only, A=1, D=0 -> 0x43)
    la   t0, phys_page1
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, 0x43
    sw   t0, 4(s1)

    # [2] VA 0x40002000 -> phys_page2 (RW, U=1, A=1, D=1 -> 0xd7)
    la   t0, phys_page2
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, 0xd7
    sw   t0, 8(s1)

    # [3] VA 0x40003000 -> invalid (0) initially
    sw   zero, 12(s1)

    # Initialize phys_page1[0] = 0x11223344, phys_page2[0] = 0xaabbccdd
    la   t0, phys_page1
    li   t1, 0x11223344
    sw   t1, 0(t0)
    la   t0, phys_page2
    li   t1, 0xaabbccdd
    sw   t1, 0(t0)

    # Set S-mode stvec to high virtual address of s_trap (0xc0000000 + offset)
    la   t0, s_trap
    li   t1, 0x40000000
    add  t0, t0, t1
    csrw stvec, t0

    # Enable Sv32 in satp: MODE=1 (bit 31) | PPN(pt_root)
    srli t0, s0, 12
    lui  t1, 0x80000
    or   t0, t0, t1
    csrw satp, t0
    sfence.vma

    # Drop M -> S jumping directly to high virtual address of s_entry!
    csrr t0, mstatus
    li   t1, ~0x1800
    and  t0, t0, t1
    li   t1, 0x0800             # MPP = S
    or   t0, t0, t1
    csrw mstatus, t0

    la   t0, s_entry
    li   t1, 0x40000000
    add  t0, t0, t1
    csrw mepc, t0
    mret

    .balign 4
s_entry:
    # ------------------------------------------------------------------
    # Running in S-mode at high VA 0xc000_xxxx with Sv32 MMU active!
    # ------------------------------------------------------------------
    li   t6, 2

    # 1) Test 4KB RW page + AMOADD.W through DTLB
    li   s2, 0x40000000
    li   t0, 100
    sw   t0, 0(s2)
    li   t1, 23
    amoadd.w t2, t1, (s2)
    bne  t2, t0, fail
    lw   t3, 0(s2)
    li   t4, 123
    bne  t3, t4, fail

    # 2) Test R-only 4KB page: read succeeds, store triggers Store Page Fault (scause=15)
    li   t6, 3
    li   s3, 0x40001000
    lw   t0, 0(s3)
    li   t1, 0x11223344
    bne  t0, t1, fail

    li   s5, 0                  # last_scause
    li   s6, 0                  # last_stval
    .option push
    .option norvc
    sw   t0, 0(s3)              # MUST fault scause=15, stval=0x40001000
    .option pop
    li   t1, 15
    bne  s5, t1, fail
    bne  s6, s3, fail

    # 3) Test U-page SUM enforcement: load fails with SUM=0 (scause=13), succeeds with SUM=1
    li   t6, 4
    li   s4, 0x40002000
    li   s5, 0
    .option push
    .option norvc
    li   s8, 3
    lw   t0, 0(s4)              # MUST fault scause=13 (SUM=0)
    mul  s8, s8, s8             # Squash younger MUL, execute once after SRET
    li   t1, 9
    bne  s8, t1, fail
    .option pop
    li   t1, 13
    bne  s5, t1, fail
    bne  s6, s4, fail

    # Set sstatus.SUM (bit 18 = 0x40000)
    li   t0, 0x40000
    csrs sstatus, t0
    lw   t1, 0(s4)
    li   t2, 0xaabbccdd
    bne  t1, t2, fail
    csrc sstatus, t0            # clear SUM

    # 4) Test Instruction Page Fault (scause=12) on non-executable page (0x40001000, X=0)
    li   t6, 5
    li   s5, 0
    la   t0, after_ipf          # PC-relative -> high VA 0xc000_xxxx
    mv   s7, t0                 # tell s_trap where to resume on IPF!
    jalr zero, s3, 0            # jump to 0x40001000 (X=0) -> IPF scause=12!
after_ipf:
    li   t1, 12
    bne  s5, t1, fail
    bne  s6, s3, fail

    # 5) Dirty L1D PTE Coherence Test:
    #    Map VA 0x40003000 -> phys_page3 via high-VA write into pt_l0[3] (DIRTY in L1D, no fence!)
    #    then sfence.vma, then immediately write & read VA 0x40003000!
    li   t6, 6
    la   t0, phys_page3         # high VA 0xc000_xxxx -> subtract 0x40000000 for PA
    li   t1, 0x40000000
    sub  t0, t0, t1
    srli t0, t0, 12
    slli t0, t0, 10
    ori  t0, t0, 0xc7           # D=1, A=1, W=1, R=1, V=1
    la   t2, pt_l0              # high VA of pt_l0
    sw   t0, 12(t2)             # DIRTY write in L1D!
    sfence.vma

    li   t3, 0x40003000
    li   t4, 0x5a5ac3c3
    sw   t4, 0(t3)
    lw   t5, 0(t3)
    bne  t5, t4, fail

    # Done! Call M-mode via SBI ECALL to exit cleanly
    li   a0, 0
    ecall

fail:
    mv   a0, t6
    ecall

    .balign 4
s_trap:
    csrr s5, scause
    csrr s6, stval
    li   t0, 12
    beq  s5, t0, s_trap_ipf
    csrr t0, sepc
    addi t0, t0, 4
    csrw sepc, t0
    sret
s_trap_ipf:
    csrw sepc, s7
    sret

    .balign 4
m_trap:
    # Check if S-mode ecall (mcause=9) -> exit with a0
    csrr t0, mcause
    li   t1, 9
    beq  t0, t1, m_exit
    li   a0, 99
m_exit:
    ebreak

    .section .data
    .balign 4096
pt_root:
    .space 4096
    .balign 4096
pt_l0:
    .space 4096
    .balign 4096
phys_page0:
    .space 4096
    .balign 4096
phys_page1:
    .space 4096
    .balign 4096
phys_page2:
    .space 4096
    .balign 4096
phys_page3:
    .space 4096
