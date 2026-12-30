# Dependency latency checks. Same RV64IMC image for every core per case.
.section .text
.globl main
main:
    mv s0,ra
    li s1,0
    li s2,256
    li s3,0x80100000
    mv s4,s3
    li s5,3
    li s6,123
    li s7,0
    sd s3,0(s3)
    ld t0,0(s3)
    bne t0,s3,failed
    call start_trigger
    .balign 32
loop:
    .option push
    .option norvc
#if CASE == 0
    .rept 16
    addi s1,s1,1
    .endr
#elif CASE == 1
    .rept 16
    mv t0,s1
    addi s1,t0,1
    .endr
#elif CASE == 2
    .rept 16
    ld s4,0(s4)
    .endr
#elif CASE == 3
    # 256 distinct cache lines. A dependent use follows each cold load.
    sd s3,0(s4)
    fence rw,rw
    ld t0,0(s4)
    addi s4,t0,64
    mv s3,s4
#else
    div t0,s6,s5
    mul t1,s5,s5
    .rept 16
    addi s1,s1,1
    .endr
    add t1,t1,t0
    add s7,s7,t1
#endif
    .option pop
    addi s2,s2,-1
    bnez s2,loop
    call stop_trigger
#if CASE == 2
    bne s4,s3,failed
#elif CASE == 3
    li t0,0x80104000
    bne s4,t0,failed
#else
    li t0,4096
    bne s1,t0,failed
#if CASE == 4
    li t0,12800
    bne s7,t0,failed
#endif
#endif
    li a0,0
    jr s0
failed:
    li a0,1
    jr s0
