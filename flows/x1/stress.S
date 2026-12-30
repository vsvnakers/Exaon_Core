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
    # Neither a wrong-path store nor an AMO can send AW or W.
    div a5,a0,a1
    beq a5,a2,good
    sd a5,0(s3)
    ld a5,0(s1)
    amoadd.d zero,a1,(s3)
    j failed
good:
    # Keep the window full across FIFO wrap. Multiply and divide share
    # destination Banks with independent and move-dependent additions.
    li a3,0
    li t2,0
    li t3,0
    li t4,64
pressure:
    divw t0,a0,a1
    .rept 16
    mv t1,t2
    addi t2,t1,1
    mul t5,a1,a1
    add t3,t3,t5
    .endr
    add a3,a3,t0
    addi t4,t4,-1
    bnez t4,pressure
    li t0,2624
    bne a3,t0,failed
    li t0,1024
    bne t2,t0,failed
    li t0,9216
    bne t3,t0,failed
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
    # W operations at byte offset four must leave the low half intact.
    # Check sign extension, exact LR/SC address, one-shot SC and rd=x0.
    csrr t0,misa
    andi t0,t0,1
    beqz t0,failed
    li t0,0x8000000012345678
    sd t0,0(s0)
    addi a0,s0,4
    li t0,0x100000001
    amoadd.w.aqrl t1,t0,(a0)
    li t2,-2147483648
    bne t1,t2,failed
    lr.w.aq t1,(a0)
    addi t2,t2,1
    bne t1,t2,failed
    sc.w.rl t1,t0,(a0)
    bnez t1,failed
    sc.w t1,zero,(a0)
    beqz t1,failed
    ld t0,0(s0)
    li t1,0x112345678
    bne t0,t1,failed
    lr.d t0,(s0)
    sb zero,7(s0)
    sc.d t1,zero,(s0)
    beqz t1,failed
    lr.w t0,(s0)
    sc.w t1,zero,(a0)
    beqz t1,failed
    sc.w t1,zero,(s0)
    beqz t1,failed
    lr.d t0,(s0)
    amoswap.d zero,t0,(s0)
    sc.d t1,zero,(s0)
    beqz t1,failed
    lr.d t0,(s0)
    sc.d t1,zero,(s0)
    bnez t1,failed
    ld t1,0(s0)
    bnez t1,failed
    # A real compiler's acquire/release sequence and compare-exchange loop.
    li sp,0x80400000
    mv a0,s0
    call exercise_atomics
    bnez a0,failed
    # Faulting atomics cannot modify rd or leave a usable reservation.
    addi a0,s0,1
    fault 5,a0,lr.w s4,(a0)
    fault 7,a0,sc.d s4,zero,(a0)
    fault 7,a0,amoadd.w s4,a0,(a0)
    fault 5,s1,lr.d s4,(s1)
    fault 7,s1,amoswap.d s4,a0,(s1)
    li a0,1
    fault 7,s2,amoadd.d s4,a0,(s2)
    ld t0,0(s2)
    bnez t0,failed
    lr.d t0,(s2)
    fault 7,s2,sc.d s4,a0,(s2)
    sc.d t1,a0,(s2)
    beqz t1,failed
    fault 7,s11,amoor.w s4,a0,(s11)
    li a0,0x1015302f
    fault 2,a0,.word 0x1015302f
    lr.d t0,(s0)
    fault 11,zero,ecall
    sc.d t1,a0,(s0)
    beqz t1,failed

    # The FP register file and its CSRs are inaccessible with FS=Off.
    li a0,0x003022f3
    fault 2,a0,.word 0x003022f3
    li a0,0xf2000053
    fault 2,a0,.word 0xf2000053
#if X1_TEST_FD
    csrr t0,misa
    andi t0,t0,40
    li t1,40
    bne t0,t1,failed
    li t0,0x2000
    csrs mstatus,t0
    csrw fcsr,zero
    li a0,7
    fcvt.d.w fa0,a0
    li a0,2
    fcvt.d.w fa1,a0
    call polynomial
    fcvt.w.d t0,fa0
    li t1,16
    bne t0,t1,failed
    li a0,0x3f800000
    fmv.w.x f0,a0
    fmv.x.d t0,f0
    li t1,0xffffffff3f800000
    bne t0,t1,failed
    # Invalid NaN box becomes canonical qNaN for a narrow computation.
    fmv.d.x f1,a0
    fadd.s f1,f1,f0
    fmv.x.w t0,f1
    li t1,0x7fc00000
    bne t0,t1,failed
    fmv.d.x f2,zero
    fcvt.d.s f3,f0
    fdiv.d f4,f3,f2
    csrr t0,fflags
    li t1,8
    bne t0,t1,failed
    csrr t0,mstatus
    bgez t0,failed
    csrw frm,zero
    lr.d zero,(s0)
    fsd f3,0(s0)
    sc.d t0,zero,(s0)
    beqz t0,failed
    fld f5,0(s0)
    feq.d t0,f3,f5
    beqz t0,failed
    addi a0,s0,1
    fault 4,a0,flw f5,1(s0)
    fault 6,a0,fsd f3,1(s0)
    fault 5,s1,fld f5,0(s1)
    fault 7,s2,fsw f3,0(s2)
    feq.d t0,f3,f5
    beqz t0,failed
    # A reserved dynamic rounding mode traps before the destination changes.
    li t0,5
    csrw frm,t0
    li a0,0x0231f2d3
    fault 2,a0,.word 0x0231f2d3
    csrw frm,zero
    feq.d t0,f3,f5
    beqz t0,failed
#else
    csrr t0,misa
    andi t0,t0,40
    bnez t0,failed
#endif
#if X1_TEST_FD
    # Force an older data fault with independent FP results in flight.
    # The handler skips the faulting load and the younger operations.
    csrw fflags,zero
    li s6,5
    mv s7,s1
    la s8,fp_fault
    addi s10,s10,1
fp_fault:
    fld f5,0(s1)
    fmul.d f5,f4,f2          # infinity * zero would raise NV
    fmadd.d f3,f3,f3,f3
    fsd f3,0(s3)             # must never send AW
fp_resume:
    bne s10,s9,failed
    frflags t0
    bnez t0,failed
    feq.d t0,f3,f5
    beqz t0,failed
    # Renamed destinations include f0. Preserve RAW, WAW, low-word
    # forwarding and NaN-boxing across the integer and FP store paths.
    fadd.d f0,f3,f3
    fmadd.d f5,f0,f0,f3
    fadd.d f0,f3,f5
    fsd f0,0(s0)
    fld f6,0(s0)
    fcvt.w.d t0,f6
    li t1,6
    bne t0,t1,failed
    li t0,0x40000000
    sw t0,4(s0)
    flw f0,4(s0)
    fadd.s f0,f0,f0
    fsw f0,0(s0)
    lwu t0,0(s0)
    li t1,0x40800000
    bne t0,t1,failed
    fmv.x.d t0,f0
    li t1,0xffffffff40800000
    bne t0,t1,failed
#endif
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
    # The harness raises IRQ after the AMO address handshake, before B.
    li t0,2048
    csrw mie,t0
    li s6,0x800000000000000b
    addi s10,s10,1
    csrsi mstatus,8
    addi a0,s0,8
    li a1,7
    amoadd.d.aqrl a2,a1,(a0)
    bnez a2,failed
    ld a2,0(a0)
    bne a2,a1,failed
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
#if X1_TEST_FD
    la t1,fp_fault
    bne t0,t1,2f
    la t0,fp_resume
    j 3f
2:
#endif
    addi t0,t0,4
3:  csrw mepc,t0
return:
    mret
failed:
    li t0,1
    sw t0,0(s11)
    j failed
