# RV64IMAC directed test. Boot ROM jumps here in M mode.
.section .text
.globl _start
_start:
    la t0,m_fault
    csrw mtvec,t0
    # Default-deny in effective S mode, including warm data.
    la s3,cell
    ld t1,0(s3)
    li s2,5
    la s4,pmp_deny
    la s5,pmp_continue
    li t0,0x20800
    csrs mstatus,t0
pmp_deny:
    ld t1,0(s3)
    j fail
pmp_continue:
    li t0,0x20000
    csrc mstatus,t0
    # Last priority NAPOT region grants S and U access.
    li t0,-1
    csrw pmpaddr15,t0
    li t0,0x1f00000000000000
    csrw pmpcfg2,t0
    # Upper word of the 64-bit bus. A UART THRE interrupt is source 1.
    li t0,0x10000000
    li t1,0x56
    sb t1,7(t0)
    lbu t2,7(t0)
    bne t1,t2,fail
    li t1,2
    sb t1,1(t0)
    li t2,0xc000000
    sw t1,4(t2)
    li t2,0xc002000
    sw t1,0(t2)
    li t2,0xc200004
    li t3,0x800
    csrr t4,mip
    and t4,t4,t3
    beqz t4,fail
    lw t4,0(t2)
    li t5,1
    bne t4,t5,fail
    lbu t5,2(t0)
    bne t5,t1,fail
    sw t4,0(t2)
    sb zero,1(t0)
    csrr t4,mip
    and t4,t4,t3
    bnez t4,fail

    # Exercise a real machine software interrupt, then timer compare.
    li t0,0x2000000
    li t1,1
    sw t1,0(t0)
    li s2,0x8000000000000003
    la s4,irq_pc
    la s5,irq_return
    csrsi mie,8
    csrsi mstatus,8
irq_pc:
    j fail
irq_return:
    csrci mie,8
    csrci mstatus,8
    li t0,0x2004000
    sd zero,0(t0)
    csrr t1,mip
    andi t1,t1,128
    beqz t1,fail
    li t1,-1
    sd t1,0(t0)
    ld t2,0(t0)
    bne t1,t2,fail
    csrr t1,mip
    andi t1,t1,128
    bnez t1,fail

    # Bad read and write responses must trap at the older memory PC.
    # The same low 32 bits select real RAM. No truncation is permitted.
    li s3,0x180000000
    li s2,5
    la s4,bad_read
    la s5,read_return
    li s6,42
bad_read:
    ld s6,0(s3)
    j fail
read_return:
    li t1,42
    bne s6,t1,fail
    # An unmapped narrow read must remain single-beat, including at
    # addresses adjacent to external MMIO. Mode 2 suppresses RLAST.
    li s3,0x30000004
    la s4,bad_mmio
    la s5,mmio_return
bad_mmio:
    lwu s6,0(s3)
    j fail
mmio_return:
    li s3,0x180000000
    li s2,7
    la s4,bad_write
    la s5,write_return
    # Neither the paired ALU nor younger groups may commit before B.
    .option push
    .balign 8
    .option norvc
bad_write:
    sd s6,0(s3)
    addi s6,s6,1
    addi s6,s6,2
    addi s6,s6,4
    j fail
    .option pop
write_return:
    li t1,42
    bne s6,t1,fail
    li s2,2
    la s4,bad_csr
    la s5,csr_return
bad_csr:
    csrr t0,0xfff
    j fail
csr_return:
    # Pair an independent ADDI with an illegal SLLIW encoding.
    # The head must retire exactly once before the tail traps.
    la s4,bad_tail
    la s5,tail_return
    li s6,0
    .option push
    .balign 8
    .option norvc
    addi s6,s6,1
bad_tail:
    .word 0x0200101b
    j fail
tail_return:
    li t0,1
    bne t0,s6,fail
    .option rvc
    .balign 8
    .option norvc
    addi s6,s6,1
    beq zero,zero,branch_target
    j fail
branch_target:
    .option pop
    li t0,2
    bne t0,s6,fail
    # Merge queued stores, preferring younger bytes. A late error on
    # the second store must suppress every younger external write.
    la s0,cell
    li t0,0x1234
    li t1,0x56
    .balign 64
    sd t0,96(s0)
    sb t1,97(s0)
    ld t2,96(s0)
    li t3,0x5634
    bne t2,t3,fail
    li s2,7
    li s3,0x180000008
    la s4,bad_queued
    la s5,after_queue
    # Warm the fetch line with a valid batch before injecting an error.
    mv t5,s3
    addi s3,s0,128
    .balign 64
batch:
    sd t0,104(s0)
bad_queued:
    sd t0,0(s3)
    sd t0,112(s0)
    sd t0,120(s0)
    fence
    beq t5,s3,fail
    sd zero,112(s0)
    sd zero,120(s0)
    fence
    mv s3,t5
    j batch
after_queue:
    ld t1,104(s0)
    bne t1,t0,fail
    ld t1,112(s0)
    bnez t1,fail
    ld t1,120(s0)
    bnez t1,fail
    la t0,fail
    csrw mtvec,t0
    li t0,7
    sd t0,0(s0)
    # B can be delayed beyond the divider completion pulse.
    divu t1,t0,t0
    li t2,1
    bne t1,t2,fail
    # Cold AMO followed by a load must not hit the pre-update word.
    amoadd.d t1,t0,(s0)
    bne t0,t1,fail
    ld t1,0(s0)
    li t2,14
    bne t1,t2,fail
    lr.d t1,(s0)
    sc.d t2,t0,(s0)
    bnez t2,fail
    sc.d t2,t1,(s0)
    beqz t2,fail
    addi t3,s0,4
    li t1,-1
    amoswap.w t2,t1,(t3)
    bnez t2,fail
    lr.w t2,(t3)
    bne t1,t2,fail
    sc.w t2,t0,(t3)
    bnez t2,fail
    ld t1,0(s0)
    li t2,0x700000007
    bne t1,t2,fail
    # A changed width or an intervening store invalidates the reservation.
    lr.d t1,(s0)
    sc.w t2,zero,(s0)
    beqz t2,fail
    lr.d t1,(s0)
    sd t1,0(s0)
    sc.d t2,zero,(s0)
    beqz t2,fail
    # Start a WRAP at beat seven. The bench poisons the following
    # (wrapped) beat once. It must be refetched, never exposed as a hit.
    addi t0,s0,0x600
    li t1,0x12345
    sd t1,0(t0)
#ifdef EXN_X1_SYSTEM
    # INCR line fills wait for RLAST. Reject a poisoned beat, then retry.
    li s2,5
    addi s3,t0,56
    la s4,bad_fill
    la s5,retry_fill
    la t3,m_fault
    csrw mtvec,t3
bad_fill:
    ld t2,56(t0)
    j fail
retry_fill:
    la t3,fail
    csrw mtvec,t3
#endif
    ld t2,56(t0)
    bnez t2,fail
    ld t3,0(t0)
    bne t1,t3,fail
    li t4,0x34
    sb t4,1(t0)
    lhu t5,0(t0)
    li t6,0x3445
    bne t5,t6,fail
    # A hot D-cache line and a stale I-cache copy must agree after FENCE.I.
    addi s1,s0,64
    li t0,0x0000806700100513  # addi a0,zero,1 / ret
    sd t0,0(s1)
    ld t1,0(s1)
    bne t1,t0,fail
    fence.i
    jalr ra,s1,0
    li t0,1
    bne a0,t0,fail
    li t0,0x00200513
    sw t0,0(s1)
    lwu t1,0(s1)
    bne t1,t0,fail
    fence.i
    jalr ra,s1,0
    li t0,2
    bne a0,t0,fail
    # A load dependent on a forwarded base must reject a stale SRAM guess.
    mv t2,s0
    ld t3,0(t2)
    addi t2,t2,64
    lwu t1,0(t2)
    li t0,0x00200513
    bne t1,t0,fail
    # Map 0x80000000 as a supervisor 1 GiB leaf. Map VA zero to
    # the same cell through two non-leaves and a read-only 4 KiB leaf.
    la t0,root
    li t1,0x200000cf
    sd t1,16(t0)
    la t1,middle
    srli t2,t1,2
    ori t2,t2,1
    sd t2,0(t0)
    # Alias the first 2 MiB of RAM at VA 0x200000.
    li t3,0x20000043
    sd t3,8(t1)
    la t2,bottom
    srli t3,t2,2
    ori t3,t3,1
    sd t3,0(t1)
    srli t3,s0,2
    ori t3,t3,0x43
    sd t3,0(t2)
    # Page 1 lacks A, page 2 lacks D, page 3 is user-readable,
    # pages 4 and 6 are execute-only. Page 7 is invalid.
    srli t3,s0,2
    ori t4,t3,3
    sd t4,8(t2)
    ori t4,t3,0x47
    sd t4,16(t2)
    ori t4,t3,0x53
    sd t4,24(t2)
    ori t4,t3,0x49
    sd t4,32(t2)
    sd t4,48(t2)
    li t4,4094
    add t4,t4,s0
    li t5,0x13
    sh t5,0(t4)
    srli t0,t0,12
    li t1,0x8000000000000000
    or t0,t0,t1
    csrw satp,t0
    sfence.vma
    la t0,on_fault
    csrw stvec,t0
    li t0,0xb100
    csrw medeleg,t0
    # MPRV uses the S mapping for data without translating M fetches.
    li t0,0x20800
    csrw mstatus,t0
    ld t1,0(zero)
    li t2,0x700000007
    bne t1,t2,fail
    la t0,supervisor
    csrw mepc,t0
    mret
supervisor:
    ld t0,0(zero)
    ld t1,0(s0)
    bne t0,t1,fail
    li t2,0x80200000
    xor t2,t2,s0
    ld t0,0(t2)
    bne t0,t1,fail
    li s2,15
    li s3,0
    la s4,ro_store
    la s5,ro_return
ro_store:
    sd zero,0(zero)
    j fail
ro_return:
    li s3,0x2000
    la s4,dirty_store
    la s5,dirty_return
dirty_store:
    sd zero,0(s3)
    j fail
dirty_return:
    ld t0,0(s0)
    li t1,0x700000007
    bne t0,t1,fail
    li s2,13
    la s4,fault_load
    li s3,0x1000
    jal s5,fault_load
    li s3,0x4000000000
    jal s5,fault_load
    li s3,0x3000
    jal s5,fault_load
    li t0,0x40000
    csrs sstatus,t0
    ld t2,0(s3)
    bne t1,t2,fail
    csrc sstatus,t0
    li s3,0x4000
    jal s5,fault_load
    li t0,0x80000
    csrs sstatus,t0
    ld t2,0(s3)
    bne t1,t2,fail
    csrc sstatus,t0
    # Fetch the first halfword from an executable page. STVAL must
    # report the missing second halfword while SEPC points at the first.
    li s2,12
    li s3,0x7000
    li s4,0x6ffe
    la s5,split_return
    jr s4
split_return:
    # Turn the cached read-only mapping into a U-mode code page.
    # The only instruction that retires in U must be ADDI, never SRET.
    ld t0,0(zero)
    li t0,0x0000007302a00513  # addi a0,zero,42 / ecall
    sd t0,0(s0)
    la t0,bottom
    srli t1,s0,2
    ori t1,t1,0x59
    sd t1,0(t0)
    sfence.vma
    fence.i
    la t0,from_user
    csrw stvec,t0
    li t0,0x100
    csrc sstatus,t0
    csrw sepc,zero
    li a0,0
    sret
.balign 4
from_user:
    la t0,fail
    csrw stvec,t0
    csrr t0,scause
    li t1,8
    bne t0,t1,fail
    csrr t0,sepc
    li t1,4
    bne t0,t1,fail
    csrr t0,sstatus
    andi t0,t0,0x100
    bnez t0,fail
    li t0,42
    bne a0,t0,fail
    # A UART access must also be mapped before reporting success.
    la t0,root
    li t1,0xcf
    sd t1,0(t0)
    sfence.vma
    li t0,0x10000000
    la t1,msg
1:  lbu t2,0(t1)
    beqz t2,fail
    sb t2,0(t0)
    addi t1,t1,1
    j 1b
fault_load:
    ld t0,0(s3)
    j fail
.balign 4
on_fault:
    csrr t3,scause
    bne t3,s2,fail
    csrr t3,stval
    bne t3,s3,fail
    csrr t3,sepc
    bne t3,s4,fail
    csrw sepc,s5
    sret
.balign 4
m_fault:
    csrr t3,mcause
    bne t3,s2,fail
    csrr t3,mepc
    bne t3,s4,fail
    bltz s2,ack_irq
    li t3,2
    beq t3,s2,resume
    csrr t3,mtval
    bne t3,s3,fail
    j resume
ack_irq:
    li t3,0x2000000
    sw zero,0(t3)
resume:
    csrw mepc,s5
    mret
.balign 4
fail: j fail
msg: .asciz "RV64 SYSTEM PASS\n"
.data
.balign 4096
cell: .zero 4096
root: .zero 4096
middle: .zero 4096
bottom: .zero 4096
