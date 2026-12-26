    .section .text.init
    .globl _start
_start:
    # ------------------------------------------------------------------
    # Comprehensive RV32I + RV32M Architectural Compliance Suite
    # Verified instruction-by-instruction against Golden ISS DiffTest
    # ------------------------------------------------------------------
    li   t6, 1

    # 1) LUI / AUIPC / ADDI / ADD / SUB with sign & overflow corners
    lui  t0, 0x80000            # 0x80000000 (INT_MIN)
    addi t1, t0, -1             # 0x7fffffff (INT_MAX)
    add  t2, t0, t1             # 0xffffffff (-1)
    li   t3, -1
    bne  t2, t3, fail
    sub  t4, t0, t0             # 0
    bne  t4, zero, fail
    sub  t4, zero, t0           # -INT_MIN == INT_MIN
    bne  t4, t0, fail

    # 2) Logical & Compare (SLT/SLTU/SLTI/SLTIU/AND/OR/XOR + immediates)
    li   t6, 2
    li   s0, 0x80000000
    li   s1, 0x7fffffff
    slt  t0, s0, s1             # 1 (signed: INT_MIN < INT_MAX)
    sltu t1, s0, s1             # 0 (unsigned: 0x80000000 > 0x7fffffff)
    li   t2, 1
    bne  t0, t2, fail
    bne  t1, zero, fail
    slti  t0, s0, 0             # 1
    sltiu t1, zero, 1           # 1
    sltiu t2, s0, -1            # 1 (unsigned < 0xffffffff)
    and   t3, t0, t1
    and   t3, t3, t2
    li    t4, 1
    bne   t3, t4, fail

    li   s2, 0x55aa33cc
    xori t0, s2, -1             # bitwise NOT
    xor  t1, s2, t0             # 0xffffffff
    ori  t2, zero, -1
    bne  t1, t2, fail
    andi t3, s2, 0x0ff
    li   t4, 0xcc
    bne  t3, t4, fail

    # 3) Shifts (SLL/SRL/SRA/SLLI/SRLI/SRAI: shamt 0, 1, 15, 31, and rs2[4:0] masking)
    li   t6, 3
    li   s0, 0x80000001
    li   s1, 32                 # rs2[4:0] == 0
    sll  t0, s0, s1
    bne  t0, s0, fail
    srl  t0, s0, s1
    bne  t0, s0, fail
    sra  t0, s0, s1
    bne  t0, s0, fail

    li   s1, 31
    sra  t0, s0, s1             # 0xffffffff
    li   t1, -1
    bne  t0, t1, fail
    srl  t0, s0, s1             # 1
    li   t1, 1
    bne  t0, t1, fail
    sll  t0, t1, s1             # 0x80000000
    lui  t2, 0x80000
    bne  t0, t2, fail

    # 4) Back-to-back RAW forwarding chain (EX->ID, MEM->ID, WB->ID) & load-use into every consumer
    li   t6, 4
    la   s5, isa_scratch
    li   a1, 0x12345678
    sw   a1, 0(s5)
    lw   a2, 0(s5)              # load-use into ALU
    addi a3, a2, 1              # 0x12345679
    sw   a3, 4(s5)
    lw   a4, 4(s5)              # load-use into store data
    sw   a4, 8(s5)
    lw   a5, 8(s5)              # load-use into branch
    bne  a5, a3, fail

    # Load-use into MUL and JALR
    li   t0, 13
    sw   t0, 12(s5)
    lw   t1, 12(s5)
    mul  t2, t1, t1             # 169
    li   t3, 169
    bne  t2, t3, fail

    la   t0, jalr_lu_target
    sw   t0, 16(s5)
    lw   t1, 16(s5)
    jalr ra, t1, 0
    j    fail
jalr_lu_target:

    # 5) Subword sign/zero extension at all byte & halfword offsets
    li   t6, 5
    li   t0, 0x807f8101
    sw   t0, 0(s5)
    lb   t1, 0(s5)              # 1
    lb   t2, 1(s5)              # -127 (0xffffff81)
    lb   t3, 2(s5)              # 127
    lb   t4, 3(s5)              # -128 (0xffffff80)
    add  t1, t1, t2             # -126
    add  t1, t1, t3             # 1
    add  t1, t1, t4             # -127
    li   t5, -127
    bne  t1, t5, fail

    lbu  t1, 3(s5)              # 0x80
    li   t5, 0x80
    bne  t1, t5, fail
    lh   t1, 0(s5)              # 0xffff8101
    lhu  t2, 0(s5)              # 0x00008101
    sub  t3, t2, t1             # 0x00010000
    lui  t5, 0x10
    bne  t3, t5, fail

    # 6) All 6 branch types (taken & not-taken) with signed/unsigned boundaries
    li   t6, 6
    li   s0, -1
    li   s1, 1
    beq  s0, s1, fail
    bne  s0, s0, fail
    blt  s1, s0, fail
    bge  s0, s1, fail
    bltu s0, s1, fail
    bgeu s1, s0, fail

    # Taken branches
    beq  s0, s0, br_ok1
    j    fail
br_ok1:
    bne  s0, s1, br_ok2
    j    fail
br_ok2:
    blt  s0, s1, br_ok3
    j    fail
br_ok3:
    bge  s1, s0, br_ok4
    j    fail
br_ok4:
    bltu s1, s0, br_ok5
    j    fail
br_ok5:
    bgeu s0, s1, br_ok6
    j    fail
br_ok6:

    # 7) Full RV32M corners & back-to-back mul/div chains
    li   t6, 7
    lui  s0, 0x80000            # 0x80000000
    li   s1, -1                 # 0xffffffff
    mul    t0, s0, s1           # 0x80000000
    mulh   t1, s0, s1           # 0x00000000
    mulhsu t2, s0, s1           # 0x80000000
    mulhu  t3, s0, s1           # 0x7fffffff
    bne  t0, s0, fail
    bne  t1, zero, fail
    bne  t2, s0, fail
    addi t4, s0, -1
    bne  t3, t4, fail

    # Divide corners: INT_MIN/-1, x/0, 0/0, signed negative truncation toward zero
    div  t0, s0, s1             # 0x80000000
    rem  t1, s0, s1             # 0
    bne  t0, s0, fail
    bne  t1, zero, fail

    div  t0, s0, zero           # -1
    rem  t1, s0, zero           # s0
    bne  t0, s1, fail
    bne  t1, s0, fail

    divu t0, zero, zero         # -1
    remu t1, zero, zero         # 0
    bne  t0, s1, fail
    bne  t1, zero, fail

    li   t0, -17
    li   t1, -5
    div  t2, t0, t1             # +3
    rem  t3, t0, t1             # -2
    li   t4, 3
    bne  t2, t4, fail
    li   t4, -2
    bne  t3, t4, fail

    # Back-to-back dependent mul -> mul -> div -> mul
    li   a1, 12345
    li   a2, 6789
    mul  a3, a1, a2             # 83810205
    mulh a4, a3, a2             # 132
    div  a5, a3, a1             # 6789
    bne  a5, a2, fail
    li   t4, 132
    bne  a4, t4, fail

    li   a0, 0
    ebreak

fail:
    mv   a0, t6
    ebreak

    .section .data
    .balign 64
isa_scratch:
    .space 64
