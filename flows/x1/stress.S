# Self-checking M-mode recovery tests. s10 is the expected trap count.
.option norvc
.section .text
.globl _start
_start:
    la t0, handler
    csrw mtvec,t0
    li s11,0x40000000
    li s10,0
    li s9,0
    li s0,0x80010000
    li s1,0x80020000
    li s2,0x80030000
    li s3,0x80040000
    # Force a 32-bit instruction at the last halfword of a line.
    j split
    .balign 64
    .space 62
split:
    li a4,42
    .option rvc
    c.addi a4,1
    .option norvc
    li a3,43
    bne a3,a4,failed
    # Demand misses, coalescing and bank conflict retries.
    ld t0,0(s0)
    ld t1,72(s0)
    ld t2,144(s0)
    ld t3,216(s0)
    ld t4,288(s0)
    ld t5,360(s0)
    ld t6,432(s0)
    ld a0,504(s0)
    ld a1,8(s0)
    or a1,a1,t0
    or a1,a1,t1
    or a1,a1,t2
    or a1,a1,t3
    or a1,a1,t4
    or a1,a1,t5
    or a1,a1,t6
    or a1,a1,a0
    bnez a1,failed
    li a0,123
    li a1,3
    # Train the store-dependence predictor at this load PC.
    li a2,41
    li a3,0
    li a4,36
    .balign 32
alias:
    div a5,a0,a1
    add a5,a5,a3
    sd a5,0(s0)
    ld a6,0(s0)
    add t1,a2,a3
    bne a6,t1,failed
    addi a3,a3,1
    bne a3,a4,alias
    li t0,0x1122334455667788
    sd t0,0(s0)
    li t0,0xacca
    sh t0,2(s0)
    li t0,0x30
    sb t0,3(s0)
    ld t1,0(s0)
    li t0,0x1122334430ca7788
    bne t0,t1,failed
    # The fall-through store must never send AW or W.
    div a5,a0,a1
    beq a5,a2,good
    sd a5,0(s3)
    ld a5,0(s1)
    j failed
good:
    li s4,55
    li s5,55
    .macro fault cause, badaddr, ins:vararg
    li s6,\cause
    mv s7,\badaddr
    la s8,1f
    addi s10,s10,1
1:  \ins
    bne s4,s5,failed
    bne s10,s9,failed
    .endm
    addi a0,s0,1
    fault 4,a0,ld s4,1(s0)
    fault 6,a0,sd s4,1(s0)
    fault 5,s1,ld s4,0(s1)
    fault 7,s2,sd s4,0(s2)
    li a0,0xffffffff
    fault 2,a0,.word 0xffffffff
    fault 11,zero,ecall
    li a0,0x1000
    fault 5,a0,ld s4,0(a0)
    fault 7,a0,sd s4,0(a0)
    # Invalidate fetched instructions and outstanding prefetches.
    call patch
    li t1,1
    bne a0,t1,failed
    la t0,patch
    li t1,0x00200513
    sw t1,0(t0)
    fence.i
    call patch
    li t1,2
    bne a0,t1,failed
    # irq held until the first accepted M external interrupt.
    li t0,2048
    csrw mie,t0
    li s6,0x800000000000000b
    addi s10,s10,1
    csrsi mstatus,8
    addi s4,s4,1
    li s5,56
    bne s4,s5,failed
    bne s10,s9,failed
    sw zero,0(s11)
    j failed
patch:
    li a0,1
    ret
.balign 4
handler:
    csrr t0,mcause
    bne t0,s6,failed
    addi s9,s9,1
    bltz t0,return
    csrr t0,mtval
    bne t0,s7,failed
    csrr t0,mepc
    bne t0,s8,failed
    addi t0,t0,4
    csrw mepc,t0
return:
    mret
failed:
    li t0,1
    sw t0,0(s11)
    j failed
