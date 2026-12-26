    .section .text.init
    .globl _start
_start:
    # ------------------------------------------------------------------
    # SoC Verification: NS16550A UART TX/RX + PLIC S-mode External IRQ
    # + SiFive Test Finisher (0x0010_0000)
    # ------------------------------------------------------------------
    la   t0, m_trap
    csrw mtvec, t0

    # Delegate S-mode external interrupt (SEIP bit 9 = 0x200)
    li   t0, 0x0200
    csrw mideleg, t0

    la   t0, s_trap
    csrw stvec, t0

    # Configure PLIC: source 1 priority = 1, Context 1 (S-mode) enable bit 1, threshold = 0
    li   s0, 0x0c000000
    li   t0, 1
    sw   t0, 4(s0)              # prio[1] = 1
    li   t0, 2
    li   t1, 0x2080
    add  t1, s0, t1
    sw   t0, 0(t1)              # ctx1 enable = (1 << 1)
    li   t1, 0x201000
    add  t1, s0, t1
    sw   zero, 0(t1)            # ctx1 threshold = 0

    # Configure UART 16550A at 0x1000_0000: enable FIFO + RX interrupt (IER[0]=1)
    li   s1, 0x10000000
    li   t0, 0x01
    sb   t0, 2(s1)              # FCR: FIFO enable
    sb   t0, 1(s1)              # IER: ERBFI = 1 (RX IRQ)

    # Print greeting via UART TX
    la   a1, msg_banner
print_loop:
    lbu  t0, 0(a1)
    beq  t0, zero, print_done
    sb   t0, 0(s1)              # THR
    addi a1, a1, 1
    j    print_loop
print_done:

    # Drop M -> S with SSTATUS.SIE = 1 and SIE.SEIE = 1
    li   t0, 0x200
    csrs sie, t0                # SEIE
    csrr t0, mstatus
    li   t1, ~0x1800
    and  t0, t0, t1
    li   t1, 0x0820             # MPP=S, SPIE=1
    or   t0, t0, t1
    csrw mstatus, t0

    la   t0, s_wait
    csrw mepc, t0
    li   s2, 0                  # rx_byte received
    mret

    .balign 4
s_wait:
    li   t0, 0x02
    csrs sstatus, t0            # SIE = 1
    li   t1, 1000
wait_rx:
    bne  s2, zero, got_rx
    addi t1, t1, -1
    bne  t1, zero, wait_rx
    j    soc_fail

got_rx:
    # Echo received byte + "OK\n"
    sb   s2, 0(s1)
    li   t0, '!'
    sb   t0, 0(s1)
    li   t0, '\n'
    sb   t0, 0(s1)

    # Verify received byte == 'X'
    li   t0, 'X'
    bne  s2, t0, soc_fail

    # Clean SiFive Test Finisher shutdown (0x5555 -> exit 0)
    li   t0, 0x00100000
    li   t1, 0x5555
    sw   t1, 0(t0)
    j    s_wait

soc_fail:
    li   t0, 0x00100000
    li   t1, 0x3333
    sw   t1, 0(t0)
    ebreak

    .balign 4
s_trap:
    csrr t0, scause
    li   t1, 0x80000009         # S-mode external interrupt (PLIC)
    bne  t0, t1, soc_fail

    # Claim PLIC Context 1
    li   t2, 0x0c201004
    lw   t3, 0(t2)
    li   t4, 1
    bne  t3, t4, soc_fail

    # Read UART RBR
    li   t5, 0x10000000
    lbu  s2, 0(t5)

    # Complete PLIC Context 1
    sw   t3, 0(t2)
    sret

    .balign 4
m_trap:
    j    soc_fail

    .section .rodata
msg_banner:
    .asciz "EXAON_SOC_UART_PLIC:"
