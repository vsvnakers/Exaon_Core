# LP64D kernels. P4 and Quasar run exactly the same image.
.section .text
.globl main
main:
    mv s0,ra
    li t0,0x6000
    csrs mstatus,t0
    csrw fcsr,zero
    li s1,0x80100000
    li s2,256
    li s3,1
    sd zero,0(s1)
    ld t0,0(s1)
    bnez t0,failed
#if CASE == 2
    fcvt.s.w fs0,zero
    fcvt.s.w fs1,s3
#elif CASE == 3
    fcvt.d.w fs0,zero
    fcvt.d.w fs1,s3
#elif CASE == 4
    fcvt.d.w fs8,s3
    .irp n,0,1,2,3,4,5,6,7
    fmv.d.x fs\n,zero
    .endr
#elif CASE == 5
    # Dot product of two 8-element vectors, warm in L1. 1 * 1 per term.
    fcvt.d.w fs0,zero
    fcvt.d.w fs1,s3
    .irp off,0,8,16,24,32,40,48,56
    fsd fs1,\off(s1)
    fsd fs1,64+\off(s1)
    .endr
    fld ft0,0(s1)
    fld ft1,64(s1)
#endif
    call start_trigger
    j loop  # Skip alignment padding inside the timing window.
    .balign 64
loop:
#if CASE == 4
    .irp n,0,1,2,3,4,5,6,7
    fmadd.d fs\n,fs8,fs8,fs\n
    .endr
#elif CASE == 5
    .irp off,0,8,16,24,32,40,48,56
    fld ft0,\off(s1)
    fld ft1,64+\off(s1)
    fmadd.d fs0,ft0,ft1,fs0
    .endr
#else
    .rept 8
#if CASE == 0
    amoadd.d.aqrl t0,s3,(s1)
#elif CASE == 1
    lr.d.aq t0,(s1)
    addi t0,t0,1
    sc.d.rl t1,t0,(s1)
    bnez t1,failed
#elif CASE == 2
    fmadd.s fs0,fs1,fs1,fs0
#elif CASE == 3
    fmadd.d fs0,fs1,fs1,fs0
#endif
    .endr
#endif
    addi s2,s2,-1
    bnez s2,loop
    call stop_trigger
#if CASE == 2
    fcvt.w.s t0,fs0
#elif CASE == 3 || CASE == 5
    fcvt.w.d t0,fs0
#elif CASE == 4
    li t1,256
    .irp n,0,1,2,3,4,5,6,7
    fcvt.w.d t0,fs\n
    bne t0,t1,failed
    .endr
#else
    ld t0,0(s1)
#endif
#if CASE != 4
    li t1,2048
    bne t0,t1,failed
#endif
    frflags t1
    bnez t1,failed
    li a0,0
    jr s0
failed:
    li a0,1
    jr s0
