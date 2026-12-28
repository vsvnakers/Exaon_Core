#ifndef EXN_DIFFTEST_HPP
#define EXN_DIFFTEST_HPP

#include <cstdint>
#include <cstdio>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

class ExnGoldenIss {
public:
  static constexpr uint32_t MEM_BASE  = 0x80000000u;
  static constexpr uint32_t MEM_WORDS = 16384u;
  static constexpr uint32_t MEM_SIZE  = MEM_WORDS * 4u;
  static constexpr uint32_t CLINT_HI  = 0x0200u;

  struct StepResult {
    bool     trapped    = false;
    bool     is_ebreak  = false;
    bool     wen        = false;
    bool     mmio_sync  = false;
    uint8_t  rd         = 0;
    uint32_t pc         = 0;
    uint32_t inst       = 0;
    uint32_t wdata      = 0;
    uint32_t trap_cause = 0;
    uint32_t trap_tval  = 0;
  };

  uint32_t pc         = MEM_BASE;
  uint32_t regs[32]   = {};
  uint8_t  priv       = 3; // 3=M, 1=S, 0=U
  uint32_t mstatus    = 0x00001800u;
  uint32_t medeleg    = 0u;
  uint32_t mideleg    = 0u;
  uint32_t mie        = 0u;
  uint32_t mtvec      = 0u;
  uint32_t mcounteren = 0u;
  uint32_t mscratch   = 0u;
  uint32_t mepc       = 0u;
  uint32_t mcause     = 0u;
  uint32_t mtval      = 0u;
  uint32_t mip_sw     = 0u;
  uint32_t pmpcfg0    = 0u;
  uint32_t pmpaddr[4] = {};
  uint32_t stvec      = 0u;
  uint32_t scounteren = 0u;
  uint32_t sscratch   = 0u;
  uint32_t sepc       = 0u;
  uint32_t scause     = 0u;
  uint32_t stval      = 0u;
  uint32_t satp       = 0u;
  bool     lr_valid   = false;
  uint32_t lr_addr    = 0u;
  std::vector<uint32_t> mem;

  ExnGoldenIss() : mem(MEM_WORDS, 0x00000013u) {}

  bool load_hex(const std::string &path) {
    std::fill(mem.begin(), mem.end(), 0x00000013u);
    std::ifstream in(path);
    if (!in)
      return false;
    std::string tok;
    uint32_t idx = 0;
    while (in >> tok) {
      if (tok[0] == '@') {
        idx = static_cast<uint32_t>(std::stoul(tok.substr(1), nullptr, 16));
        continue;
      }
      if (idx < MEM_WORDS)
        mem[idx++] = static_cast<uint32_t>(std::stoul(tok, nullptr, 16));
    }
    pc         = MEM_BASE;
    for (uint32_t &r : regs)
      r = 0;
    priv       = 3;
    mstatus    = 0x00001800u;
    medeleg    = 0u;
    mideleg    = 0u;
    mie        = 0u;
    mtvec      = 0u;
    mcounteren = 0u;
    mscratch   = 0u;
    mepc       = 0u;
    mcause     = 0u;
    mtval      = 0u;
    mip_sw     = 0u;
    pmpcfg0    = 0u;
    for (uint32_t &p : pmpaddr) p = 0u;
    stvec      = 0u;
    scounteren = 0u;
    sscratch   = 0u;
    sepc       = 0u;
    scause     = 0u;
    stval      = 0u;
    satp       = 0u;
    lr_valid   = false;
    lr_addr    = 0u;
    return true;
  }

  void take_irq(uint32_t cause) {
    lr_valid = false;
    const uint32_t code = cause & 0xfu;
    const bool to_s = (priv != 3) && ((mideleg >> code) & 1u);
    if (to_s) {
      sepc   = pc & ~1u;
      scause = cause;
      stval  = 0u;
      uint32_t sie_bit = (mstatus >> 1) & 1u;
      mstatus = (mstatus & ~0x122u) | (sie_bit << 5) | ((priv & 1u) << 8);
      priv = 1;
      pc = (stvec & 1u) ? ((stvec & ~3u) + (code << 2)) : (stvec & ~3u);
    } else {
      mepc   = pc & ~1u;
      mcause = cause;
      mtval  = 0u;
      uint32_t mie_bit = (mstatus >> 3) & 1u;
      mstatus = (mstatus & ~0x1888u) | (mie_bit << 7) | (uint32_t(priv) << 11);
      priv = 3;
      pc = (mtvec & 1u) ? ((mtvec & ~3u) + (code << 2)) : (mtvec & ~3u);
    }
  }

  void sync_reg(uint8_t rd, uint32_t val) {
    if (rd != 0)
      regs[rd] = val;
  }

  StepResult step() {
    StepResult res;
    res.pc = pc;

    auto trap = [&](uint32_t cause, uint32_t tval) -> StepResult {
      res.trapped    = true;
      res.trap_cause = cause;
      res.trap_tval  = tval;
      lr_valid       = false;
      const bool to_s = (priv != 3) && (cause < 16u) && ((medeleg >> cause) & 1u);
      if (to_s) {
        sepc   = pc & ~1u;
        scause = cause;
        stval  = tval;
        uint32_t sie_bit = (mstatus >> 1) & 1u;
        mstatus = (mstatus & ~0x122u) | (sie_bit << 5) | ((priv & 1u) << 8);
        priv = 1;
        pc   = stvec & ~3u;
      } else {
        mepc   = pc & ~1u;
        mcause = cause;
        mtval  = tval;
        uint32_t mie_bit = (mstatus >> 3) & 1u;
        mstatus = (mstatus & ~0x1888u) | (mie_bit << 7) | (uint32_t(priv) << 11);
        priv = 3;
        pc   = mtvec & ~3u;
      }
      return res;
    };

    uint32_t fetch_pa0 = 0u;
    if (!translate(pc, 0u, fetch_pa0))
      return trap(12u, pc);

    const uint16_t h0 = read_half_raw(fetch_pa0);
    const bool is_rvc = ((h0 & 3u) != 3u);
    uint32_t raw_inst = 0u;
    uint32_t inst     = 0u;
    bool rvc_illegal  = false;

    if (is_rvc) {
      raw_inst = h0;
      inst     = expand_rvc(h0, rvc_illegal);
    } else {
      uint32_t fetch_pa1 = 0u;
      if (!translate(pc + 2u, 0u, fetch_pa1))
        return trap(12u, pc + 2u);
      const uint16_t h1 = read_half_raw(fetch_pa1);
      raw_inst = (uint32_t(h1) << 16) | uint32_t(h0);
      inst     = raw_inst;
    }
    res.inst = raw_inst;

    if (rvc_illegal)
      return trap(2u, raw_inst);

    const uint32_t opcode = inst & 0x7fu;
    const uint8_t  rd     = static_cast<uint8_t>((inst >> 7) & 0x1fu);
    const uint32_t funct3 = (inst >> 12) & 0x7u;
    const uint8_t  rs1    = static_cast<uint8_t>((inst >> 15) & 0x1fu);
    const uint8_t  rs2    = static_cast<uint8_t>((inst >> 20) & 0x1fu);
    const uint32_t funct7 = (inst >> 25) & 0x7fu;

    const uint32_t v1 = regs[rs1];
    const uint32_t v2 = regs[rs2];
    const uint32_t fallthrough = pc + (is_rvc ? 2u : 4u);
    uint32_t next_pc  = fallthrough;

    auto commit_rd = [&](uint8_t dst, uint32_t val) {
      if (dst != 0) {
        regs[dst] = val;
        res.wen   = true;
        res.rd    = dst;
        res.wdata = val;
      }
    };

    auto sext = [](uint32_t v, unsigned bits) -> uint32_t {
      uint32_t m = 1u << (bits - 1u);
      return (v ^ m) - m;
    };

    switch (opcode) {
    case 0x37: { // LUI
      commit_rd(rd, inst & 0xfffff000u);
      break;
    }
    case 0x17: { // AUIPC
      commit_rd(rd, pc + (inst & 0xfffff000u));
      break;
    }
    case 0x6f: { // JAL
      uint32_t imm = ((inst >> 31) & 1u) << 20 |
                     ((inst >> 21) & 0x3ffu) << 1 |
                     ((inst >> 20) & 1u) << 11 |
                     ((inst >> 12) & 0xffu) << 12;
      uint32_t target = pc + sext(imm, 21);
      commit_rd(rd, fallthrough);
      next_pc = target;
      break;
    }
    case 0x67: { // JALR
      if (funct3 != 0u)
        return trap(2u, raw_inst);
      uint32_t imm = sext((inst >> 20) & 0xfffu, 12);
      uint32_t target = (v1 + imm) & ~1u;
      commit_rd(rd, fallthrough);
      next_pc = target;
      break;
    }
    case 0x63: { // BRANCH
      if (funct3 == 2u || funct3 == 3u)
        return trap(2u, raw_inst);
      uint32_t imm = ((inst >> 31) & 1u) << 12 |
                     ((inst >> 7) & 1u) << 11 |
                     ((inst >> 25) & 0x3fu) << 5 |
                     ((inst >> 8) & 0xfu) << 1;
      bool taken = false;
      switch (funct3) {
      case 0: taken = (v1 == v2); break;
      case 1: taken = (v1 != v2); break;
      case 4: taken = (static_cast<int32_t>(v1) < static_cast<int32_t>(v2)); break;
      case 5: taken = (static_cast<int32_t>(v1) >= static_cast<int32_t>(v2)); break;
      case 6: taken = (v1 < v2); break;
      case 7: taken = (v1 >= v2); break;
      default: break;
      }
      if (taken)
        next_pc = pc + sext(imm, 13);
      break;
    }
    case 0x03: { // LOAD
      if (funct3 != 0u && funct3 != 1u && funct3 != 2u && funct3 != 4u && funct3 != 5u)
        return trap(2u, raw_inst);
      uint32_t addr = v1 + sext((inst >> 20) & 0xfffu, 12);
      if (((funct3 == 1u || funct3 == 5u) && (addr & 1u)) ||
          (funct3 == 2u && (addr & 3u)))
        return trap(4u, addr);
      uint32_t pa = 0u;
      if (!translate(addr, 1u, pa))
        return trap(13u, addr);
      if ((pa >> 16) == CLINT_HI) {
        res.mmio_sync = true;
        commit_rd(rd, 0u);
        break;
      }
      uint32_t word = read_word_raw(pa & ~3u);
      uint32_t shifted = word >> ((pa & 3u) * 8u);
      uint32_t val = 0u;
      switch (funct3) {
      case 0: val = sext(shifted & 0xffu, 8); break;
      case 1: val = sext(shifted & 0xffffu, 16); break;
      case 2: val = shifted; break;
      case 4: val = shifted & 0xffu; break;
      case 5: val = shifted & 0xffffu; break;
      default: break;
      }
      commit_rd(rd, val);
      break;
    }
    case 0x23: { // STORE
      if (funct3 > 2u)
        return trap(2u, raw_inst);
      uint32_t imm = (((inst >> 25) & 0x7fu) << 5) | ((inst >> 7) & 0x1fu);
      uint32_t addr = v1 + sext(imm, 12);
      if ((funct3 == 1u && (addr & 1u)) || (funct3 == 2u && (addr & 3u)))
        return trap(6u, addr);
      uint32_t pa = 0u;
      if (!translate(addr, 2u, pa))
        return trap(15u, addr);
      if (lr_valid && ((addr & ~3u) == lr_addr))
        lr_valid = false;
      if ((pa >> 16) != CLINT_HI) {
        uint32_t mask = (funct3 == 0u) ? (0x1u << (pa & 3u)) :
                        (funct3 == 1u) ? (0x3u << (pa & 3u)) : 0xfu;
        uint32_t wdata = v2 << ((pa & 3u) * 8u);
        write_word_masked(pa & ~3u, wdata, mask);
      }
      break;
    }
    case 0x2f: { // RV32A (LR.W / SC.W / AMO*.W)
      if (funct3 != 2u)
        return trap(2u, raw_inst);
      const uint32_t funct5 = (inst >> 27) & 0x1fu;
      if (funct5 == 0x02u && rs2 != 0u)
        return trap(2u, raw_inst);
      bool valid_amo = (funct5 == 0x02u || funct5 == 0x03u || funct5 == 0x01u ||
                        funct5 == 0x00u || funct5 == 0x04u || funct5 == 0x0cu ||
                        funct5 == 0x08u || funct5 == 0x10u || funct5 == 0x14u ||
                        funct5 == 0x18u || funct5 == 0x1cu);
      if (!valid_amo)
        return trap(2u, raw_inst);
      const uint32_t addr = v1;
      if (addr & 3u)
        return trap((funct5 == 0x02u) ? 4u : 6u, addr);
      uint32_t pa = 0u;
      if (funct5 == 0x02u) { // LR.W
        if (!translate(addr, 1u, pa))
          return trap(13u, addr);
        lr_valid = true;
        lr_addr  = addr;
        commit_rd(rd, read_word_raw(pa));
      } else if (funct5 == 0x03u) { // SC.W
        if (lr_valid && lr_addr == addr) {
          if (!translate(addr, 2u, pa))
            return trap(15u, addr);
          write_word_masked(pa, v2, 0xfu);
          commit_rd(rd, 0u);
        } else {
          commit_rd(rd, 1u);
        }
        lr_valid = false;
      } else { // AMO*.W
        if (!translate(addr, 3u, pa))
          return trap(15u, addr);
        if (lr_valid && lr_addr == addr)
          lr_valid = false;
        const uint32_t oldv = read_word_raw(pa);
        uint32_t newv = v2;
        switch (funct5) {
        case 0x01u: newv = v2; break;
        case 0x00u: newv = oldv + v2; break;
        case 0x04u: newv = oldv ^ v2; break;
        case 0x0cu: newv = oldv & v2; break;
        case 0x08u: newv = oldv | v2; break;
        case 0x10u: newv = (int32_t(oldv) < int32_t(v2)) ? oldv : v2; break;
        case 0x14u: newv = (int32_t(oldv) > int32_t(v2)) ? oldv : v2; break;
        case 0x18u: newv = (oldv < v2) ? oldv : v2; break;
        case 0x1cu: newv = (oldv > v2) ? oldv : v2; break;
        default: break;
        }
        write_word_masked(pa, newv, 0xfu);
        commit_rd(rd, oldv);
      }
      break;
    }
    case 0x13: { // OP-IMM
      uint32_t imm = sext((inst >> 20) & 0xfffu, 12);
      uint32_t shamt = (inst >> 20) & 0x1fu;
      uint32_t val = 0u;
#ifdef EXN_ZBA_ZBB
      if (funct3 == 1 && funct7 == 0x30) {
        switch (shamt) {
        case 0: val = v1 ? __builtin_clz(v1) : 32; break;
        case 1: val = v1 ? __builtin_ctz(v1) : 32; break;
        case 2: val = __builtin_popcount(v1); break;
        case 4: val = sext(v1 & 255u, 8); break;
        case 5: val = sext(v1 & 65535u, 16); break;
        default: return trap(2u, raw_inst);
        }
      } else if (funct3 == 5 && imm == 0x287) {
        for (unsigned b = 0; b < 32; b += 8)
          if ((v1 >> b) & 255u) val |= 255u << b;
      } else if (funct3 == 5 && imm == 0x698) {
        val = __builtin_bswap32(v1);
      } else if (funct3 == 5 && funct7 == 0x30) {
        val = uint32_t(((uint64_t(v1) << 32) | v1) >> shamt);
      } else
#endif
      switch (funct3) {
      case 0: val = v1 + imm; break;
      case 1:
        if (funct7 != 0u)
          return trap(2u, raw_inst);
        val = v1 << shamt;
        break;
      case 2: val = (static_cast<int32_t>(v1) < static_cast<int32_t>(imm)) ? 1u : 0u; break;
      case 3: val = (v1 < imm) ? 1u : 0u; break;
      case 4: val = v1 ^ imm; break;
      case 5:
        if (funct7 == 0x00u)
          val = v1 >> shamt;
        else if (funct7 == 0x20u)
          val = static_cast<uint32_t>(static_cast<int32_t>(v1) >> shamt);
        else
          return trap(2u, raw_inst);
        break;
      case 6: val = v1 | imm; break;
      case 7: val = v1 & imm; break;
      default: break;
      }
      commit_rd(rd, val);
      break;
    }
    case 0x33: { // OP / M-ext
      uint32_t val = 0u;
      if (funct7 == 0x01u) {
        switch (funct3) {
        case 0: val = static_cast<uint32_t>(uint64_t(v1) * uint64_t(v2)); break;
        case 1: val = static_cast<uint32_t>((int64_t(int32_t(v1)) * int64_t(int32_t(v2))) >> 32); break;
        case 2: val = static_cast<uint32_t>((int64_t(int32_t(v1)) * int64_t(uint64_t(v2))) >> 32); break;
        case 3: val = static_cast<uint32_t>((uint64_t(v1) * uint64_t(v2)) >> 32); break;
        case 4:
          if (v2 == 0u) val = 0xffffffffu;
          else if (v1 == 0x80000000u && v2 == 0xffffffffu) val = 0x80000000u;
          else val = static_cast<uint32_t>(int32_t(v1) / int32_t(v2));
          break;
        case 5:
          val = (v2 == 0u) ? 0xffffffffu : (v1 / v2);
          break;
        case 6:
          if (v2 == 0u) val = v1;
          else if (v1 == 0x80000000u && v2 == 0xffffffffu) val = 0u;
          else val = static_cast<uint32_t>(int32_t(v1) % int32_t(v2));
          break;
        case 7:
          val = (v2 == 0u) ? v1 : (v1 % v2);
          break;
        default: break;
        }
      } else if (funct7 == 0x00u) {
        switch (funct3) {
        case 0: val = v1 + v2; break;
        case 1: val = v1 << (v2 & 0x1fu); break;
        case 2: val = (static_cast<int32_t>(v1) < static_cast<int32_t>(v2)) ? 1u : 0u; break;
        case 3: val = (v1 < v2) ? 1u : 0u; break;
        case 4: val = v1 ^ v2; break;
        case 5: val = v1 >> (v2 & 0x1fu); break;
        case 6: val = v1 | v2; break;
        case 7: val = v1 & v2; break;
        default: break;
        }
#ifdef EXN_ZBA_ZBB
      } else if (funct7 == 0x10 && (funct3 == 2 || funct3 == 4 || funct3 == 6)) {
        val = v2 + (v1 << (funct3 / 2));
      } else if (funct7 == 0x20 && funct3 == 4) {
        val = v1 ^ ~v2;
      } else if (funct7 == 0x20 && funct3 == 6) {
        val = v1 | ~v2;
      } else if (funct7 == 0x20 && funct3 == 7) {
        val = v1 & ~v2;
      } else if (funct7 == 4 && funct3 == 4 && rs2 == 0) {
        val = v1 & 65535u;
      } else if (funct7 == 5 && funct3 >= 4) {
        bool less = (funct3 & 1) ? (v1 < v2) : (int32_t(v1) < int32_t(v2));
        val = (less != bool(funct3 & 2)) ? v1 : v2;
      } else if (funct7 == 0x30 && (funct3 == 1 || funct3 == 5)) {
        uint64_t repeated = (uint64_t(v1) << 32) | v1;
        unsigned shift = v2 & 31;
        val = uint32_t(repeated >> (funct3 == 1 ? 32 - shift : shift));
#endif
      } else if (funct7 == 0x20u && (funct3 == 0u || funct3 == 5u)) {
        val = (funct3 == 0u)
                  ? (v1 - v2)
                  : static_cast<uint32_t>(static_cast<int32_t>(v1) >> (v2 & 0x1fu));
      } else {
        return trap(2u, raw_inst);
      }
      commit_rd(rd, val);
      break;
    }
    case 0x0f: { // FENCE / FENCE.I
      if (funct3 != 0u && funct3 != 1u)
        return trap(2u, raw_inst);
      break;
    }
    case 0x73: { // SYSTEM / CSR
      if (funct3 == 0u) {
        if (inst == 0x00000073u) { // ECALL
          uint32_t ecause = (priv == 3) ? 11u : (priv == 1) ? 9u : 8u;
          return trap(ecause, 0u);
        } else if (inst == 0x00100073u) { // EBREAK
          res.is_ebreak = true;
        } else if (inst == 0x30200073u) { // MRET
          if (priv != 3) return trap(2u, raw_inst);
          lr_valid = false;
          uint8_t mpp = static_cast<uint8_t>((mstatus >> 11) & 3u);
          if (mpp == 2) mpp = 0;
          uint32_t mpie = (mstatus >> 7) & 1u;
          mstatus = (mstatus & ~0x1888u) | (mpie << 3) | (1u << 7);
          if (mpp != 3) mstatus &= ~(1u << 17); // clear MPRV
          priv = mpp;
          next_pc = mepc;
        } else if (inst == 0x10200073u) { // SRET
          if (priv == 0 || (priv == 1 && ((mstatus >> 22) & 1u)))
            return trap(2u, raw_inst);
          lr_valid = false;
          uint8_t spp = static_cast<uint8_t>((mstatus >> 8) & 1u);
          uint32_t spie = (mstatus >> 5) & 1u;
          mstatus = (mstatus & ~0x122u) | (spie << 1) | (1u << 5);
          mstatus &= ~(1u << 17);
          priv = spp;
          next_pc = sepc;
        } else if (inst == 0x10500073u) { // WFI
          if (priv == 0 || (priv == 1 && ((mstatus >> 21) & 1u)))
            return trap(2u, raw_inst);
        } else if (((inst >> 25) == 0x09u) && (rd == 0u)) { // SFENCE.VMA
          if (priv == 0 || (priv == 1 && ((mstatus >> 20) & 1u)))
            return trap(2u, raw_inst);
        } else {
          return trap(2u, raw_inst);
        }
      } else if (funct3 != 4u) {
        const uint32_t csr_addr = (inst >> 20) & 0xfffu;
        const uint32_t op       = funct3 & 3u;
        const bool write_intent = (op == 1u) || (rs1 != 0u);
        uint32_t csr_val = 0u;
        bool valid = read_csr(csr_addr, csr_val);
        if (!valid || (((csr_addr >> 10) == 3u) && write_intent))
          return trap(2u, raw_inst);
        if (csr_addr == 0x344u || csr_addr == 0x144u ||
            csr_addr == 0xb00u || csr_addr == 0xb80u ||
            csr_addr == 0xb02u || csr_addr == 0xb82u ||
            csr_addr == 0xc00u || csr_addr == 0xc80u ||
            csr_addr == 0xc01u || csr_addr == 0xc81u ||
            csr_addr == 0xc02u || csr_addr == 0xc82u)
          res.mmio_sync = true;
        const uint32_t src = (funct3 & 4u) ? uint32_t(rs1) : v1;
        uint32_t next_csr = csr_val;
        if (op == 1u) next_csr = src;
        else if (op == 2u) next_csr = csr_val | src;
        else if (op == 3u) next_csr = csr_val & ~src;
        if (write_intent)
          write_csr(csr_addr, next_csr);
        commit_rd(rd, csr_val);
      } else {
        return trap(2u, raw_inst);
      }
      break;
    }
    default:
      return trap(2u, raw_inst);
    }

    pc = next_pc;
    return res;
  }

private:
  bool translate(uint32_t va, uint32_t acc, uint32_t &pa_out) const {
    uint8_t eff_priv = priv;
    if (acc != 0u && priv == 3 && ((mstatus >> 17) & 1u)) {
      eff_priv = static_cast<uint8_t>((mstatus >> 11) & 3u);
      if (eff_priv == 2) eff_priv = 0;
    }
    if (((satp >> 31) == 0u) || (eff_priv == 3)) {
      pa_out = va;
      return true;
    }
    const bool sum = (mstatus >> 18) & 1u;
    const bool mxr = (mstatus >> 19) & 1u;
    uint32_t a = (satp & 0x000fffffu) << 12;
    for (int level = 1; level >= 0; --level) {
      uint32_t vpn = (level == 1) ? ((va >> 22) & 0x3ffu) : ((va >> 12) & 0x3ffu);
      uint32_t pte_addr = a + (vpn << 2);
      if (pte_addr < MEM_BASE || pte_addr >= MEM_BASE + MEM_SIZE)
        return false;
      uint32_t pte = read_word_raw(pte_addr);
      bool v = pte & 1u;
      bool r = (pte >> 1) & 1u;
      bool w = (pte >> 2) & 1u;
      bool x = (pte >> 3) & 1u;
      bool u = (pte >> 4) & 1u;
      bool a_bit = (pte >> 6) & 1u;
      bool d_bit = (pte >> 7) & 1u;
      if (!v || (!r && w) || ((pte >> 30) != 0u))
        return false;
      if (r || x) {
        if (level == 1 && (((pte >> 10) & 0x3ffu) != 0u))
          return false;
        if (!a_bit) return false;
        if (acc == 0u) {
          if (!x) return false;
          if ((eff_priv == 0 && !u) || (eff_priv == 1 && u)) return false;
        } else if (acc == 1u) {
          if (!(r || (mxr && x))) return false;
          if ((eff_priv == 0 && !u) || (eff_priv == 1 && u && !sum)) return false;
        } else if (acc == 2u) {
          if (!w || !d_bit) return false;
          if ((eff_priv == 0 && !u) || (eff_priv == 1 && u && !sum)) return false;
        } else {
          if (!r || !w || !d_bit) return false;
          if ((eff_priv == 0 && !u) || (eff_priv == 1 && u && !sum)) return false;
        }
        uint32_t ppn_hi = (pte >> 20) & 0x3ffu;
        uint32_t ppn_lo = (level == 1) ? ((va >> 12) & 0x3ffu) : ((pte >> 10) & 0x3ffu);
        pa_out = (ppn_hi << 22) | (ppn_lo << 12) | (va & 0xfffu);
        return true;
      }
      if (level == 0)
        return false;
      a = ((pte >> 10) & 0x000fffffu) << 12;
    }
    return false;
  }

  uint16_t read_half_raw(uint32_t addr) const {
    uint32_t w = read_word_raw(addr & ~3u);
    return (addr & 2u) ? static_cast<uint16_t>(w >> 16) : static_cast<uint16_t>(w & 0xffffu);
  }

  uint32_t read_word_raw(uint32_t addr) const {
    if (addr >= MEM_BASE && addr < MEM_BASE + MEM_SIZE)
      return mem[(addr - MEM_BASE) >> 2];
    return 0u;
  }

  void write_word_masked(uint32_t addr, uint32_t wdata, uint32_t mask) {
    if (addr < MEM_BASE || addr >= MEM_BASE + MEM_SIZE)
      return;
    uint32_t &slot = mem[(addr - MEM_BASE) >> 2];
    if (mask & 1u) slot = (slot & 0xffffff00u) | (wdata & 0x000000ffu);
    if (mask & 2u) slot = (slot & 0xffff00ffu) | (wdata & 0x0000ff00u);
    if (mask & 4u) slot = (slot & 0xff00ffffu) | (wdata & 0x00ff0000u);
    if (mask & 8u) slot = (slot & 0x00ffffffu) | (wdata & 0xff000000u);
  }

  static uint32_t expand_rvc(uint16_t c, bool &illegal) {
    illegal = false;
    const uint32_t op    = c & 3u;
    const uint32_t f3    = (c >> 13) & 7u;
    const uint32_t rd    = (c >> 7) & 31u;
    const uint32_t rs2   = (c >> 2) & 31u;
    const uint32_t rdp   = 8u | ((c >> 2) & 7u);
    const uint32_t rs1p  = 8u | ((c >> 7) & 7u);
    const uint32_t rs2p  = 8u | ((c >> 2) & 7u);
    auto b = [&](unsigned bit) -> uint32_t { return (c >> bit) & 1u; };
    auto bits = [&](unsigned hi, unsigned lo) -> uint32_t {
      return (c >> lo) & ((1u << (hi - lo + 1u)) - 1u);
    };

    const uint32_t imm_ci = ((b(12) ? 0x3fu : 0u) << 6) | (b(12) << 5) | bits(6, 2);
    const uint32_t cj10_1 = (b(8) << 9) | (bits(10, 9) << 7) | (b(6) << 6) |
                            (b(7) << 5) | (b(2) << 4) | (b(11) << 3) | bits(5, 3);
    const uint32_t cj_s   = b(12);
    const uint32_t cj_base = (cj_s << 31) | (cj10_1 << 21) | (cj_s << 20) |
                             ((cj_s ? 0xffu : 0u) << 12) | 0x6fu;

    if (op == 0u) {
      if (f3 == 0u) { // C.ADDI4SPN
        if (bits(12, 5) == 0u) { illegal = true; return 0u; }
        uint32_t imm = (bits(10, 7) << 6) | (bits(12, 11) << 4) | (b(5) << 3) | (b(6) << 2);
        return (imm << 20) | (2u << 15) | (rdp << 7) | 0x13u;
      } else if (f3 == 2u) { // C.LW
        uint32_t imm = (b(5) << 6) | (bits(12, 10) << 3) | (b(6) << 2);
        return (imm << 20) | (rs1p << 15) | (2u << 12) | (rdp << 7) | 0x03u;
      } else if (f3 == 6u) { // C.SW
        uint32_t imm = (b(5) << 6) | (bits(12, 10) << 3) | (b(6) << 2);
        return ((imm >> 5) << 25) | (rs2p << 20) | (rs1p << 15) | (2u << 12) | ((imm & 31u) << 7) | 0x23u;
      }
      illegal = true; return 0u;
    } else if (op == 1u) {
      switch (f3) {
      case 0u: return (imm_ci << 20) | (rd << 15) | (rd << 7) | 0x13u; // C.ADDI / C.NOP
      case 1u: return cj_base | (1u << 7);                             // C.JAL
      case 2u: return (imm_ci << 20) | (rd << 7) | 0x13u;              // C.LI
      case 3u: {
        if ((b(12) == 0u) && (bits(6, 2) == 0u)) { illegal = true; return 0u; }
        if (rd == 2u) {
          uint32_t imm = ((b(12) ? 7u : 0u) << 9) | (bits(4, 3) << 7) | (b(5) << 6) |
                         (b(2) << 5) | (b(6) << 4);
          return (imm << 20) | (2u << 15) | (2u << 7) | 0x13u;
        }
        uint32_t imm20 = ((b(12) ? 0x7fffu : 0u) << 5) | bits(6, 2);
        return (imm20 << 12) | (rd << 7) | 0x37u;
      }
      case 4u: {
        uint32_t sub = bits(11, 10);
        if (sub == 0u) {
          if (b(12)) { illegal = true; return 0u; }
          return (bits(6, 2) << 20) | (rs1p << 15) | (5u << 12) | (rs1p << 7) | 0x13u;
        } else if (sub == 1u) {
          if (b(12)) { illegal = true; return 0u; }
          return (0x20u << 25) | (bits(6, 2) << 20) | (rs1p << 15) | (5u << 12) | (rs1p << 7) | 0x13u;
        } else if (sub == 2u) {
          return (imm_ci << 20) | (rs1p << 15) | (7u << 12) | (rs1p << 7) | 0x13u;
        } else {
          if (b(12)) { illegal = true; return 0u; }
          uint32_t aop = bits(6, 5);
          if (aop == 0u) return (0x20u << 25) | (rs2p << 20) | (rs1p << 15) | (rs1p << 7) | 0x33u;
          if (aop == 1u) return (rs2p << 20) | (rs1p << 15) | (4u << 12) | (rs1p << 7) | 0x33u;
          if (aop == 2u) return (rs2p << 20) | (rs1p << 15) | (6u << 12) | (rs1p << 7) | 0x33u;
          return (rs2p << 20) | (rs1p << 15) | (7u << 12) | (rs1p << 7) | 0x33u;
        }
      }
      case 5u: return cj_base; // C.J
      case 6u:
      case 7u: { // C.BEQZ / C.BNEZ
        uint32_t s = b(12);
        uint32_t i10_5 = ((s ? 7u : 0u) << 3) | (bits(6, 5) << 1) | b(2);
        uint32_t i4_1  = (bits(11, 10) << 2) | bits(4, 3);
        uint32_t bf3   = (f3 == 6u) ? 0u : 1u;
        return (s << 31) | (i10_5 << 25) | (rs1p << 15) | (bf3 << 12) | (i4_1 << 8) | (s << 7) | 0x63u;
      }
      default: illegal = true; return 0u;
      }
    } else if (op == 2u) {
      if (f3 == 0u) { // C.SLLI
        if (b(12)) { illegal = true; return 0u; }
        return (bits(6, 2) << 20) | (rd << 15) | (1u << 12) | (rd << 7) | 0x13u;
      } else if (f3 == 2u) { // C.LWSP
        if (rd == 0u) { illegal = true; return 0u; }
        uint32_t imm = (bits(3, 2) << 6) | (b(12) << 5) | (bits(6, 4) << 2);
        return (imm << 20) | (2u << 15) | (2u << 12) | (rd << 7) | 0x03u;
      } else if (f3 == 4u) {
        if (!b(12)) {
          if (rs2 == 0u) {
            if (rd == 0u) { illegal = true; return 0u; }
            return (rd << 15) | 0x67u; // C.JR
          }
          return (rs2 << 20) | (rd << 7) | 0x33u; // C.MV
        } else {
          if (rs2 == 0u) {
            if (rd == 0u) return 0x00100073u; // C.EBREAK
            return (rd << 15) | (1u << 7) | 0x67u; // C.JALR
          }
          return (rs2 << 20) | (rd << 15) | (rd << 7) | 0x33u; // C.ADD
        }
      } else if (f3 == 6u) { // C.SWSP
        uint32_t imm = (bits(8, 7) << 6) | (bits(12, 9) << 2);
        return ((imm >> 5) << 25) | (rs2 << 20) | (2u << 15) | (2u << 12) | ((imm & 31u) << 7) | 0x23u;
      }
      illegal = true; return 0u;
    }
    illegal = true;
    return 0u;
  }

  bool read_csr(uint32_t addr, uint32_t &out) const {
    const uint8_t min_priv = static_cast<uint8_t>((addr >> 8) & 3u);
    if (priv < min_priv) return false;
    if (priv == 1 && ((mstatus >> 20) & 1u) && addr == 0x180u) return false;
    auto cnt_ok = [&](unsigned bit) -> bool {
      return (priv == 3) || (((mcounteren >> bit) & 1u) &&
             ((priv == 1) || ((scounteren >> bit) & 1u)));
    };
    switch (addr) {
    case 0x100u: out = mstatus & 0x000c0122u; return true;
    case 0x104u: out = mie & mideleg; return true;
    case 0x105u: out = stvec; return true;
    case 0x106u: out = scounteren; return true;
    case 0x10au: out = 0u; return true;
    case 0x140u: out = sscratch; return true;
    case 0x141u: out = sepc; return true;
    case 0x142u: out = scause; return true;
    case 0x143u: out = stval; return true;
    case 0x144u: out = mip_sw & mideleg; return true;
    case 0x180u: out = satp; return true;
    case 0x300u: out = mstatus; return true;
    case 0x301u: out = 0x40141105u; return true;
    case 0x302u: out = medeleg; return true;
    case 0x303u: out = mideleg; return true;
    case 0x304u: out = mie; return true;
    case 0x305u: out = mtvec; return true;
    case 0x306u: out = mcounteren; return true;
    case 0x30au: case 0x310u: case 0x31au: case 0x320u: out = 0u; return true;
    case 0x340u: out = mscratch; return true;
    case 0x341u: out = mepc; return true;
    case 0x342u: out = mcause; return true;
    case 0x343u: out = mtval; return true;
    case 0x344u: out = mip_sw; return true;
    case 0x3a0u: out = pmpcfg0; return true;
    case 0x3a1u: case 0x3a2u: case 0x3a3u: out = 0u; return true;
    case 0x3b0u: out = pmpaddr[0]; return true;
    case 0x3b1u: out = pmpaddr[1]; return true;
    case 0x3b2u: out = pmpaddr[2]; return true;
    case 0x3b3u: out = pmpaddr[3]; return true;
    case 0xb00u: case 0xb80u: case 0xb02u: case 0xb82u: out = 0u; return true;
    case 0xc00u: case 0xc80u: out = 0u; return cnt_ok(0);
    case 0xc01u: case 0xc81u: out = 0u; return cnt_ok(1);
    case 0xc02u: case 0xc82u: out = 0u; return cnt_ok(2);
    case 0xf11u: case 0xf12u: case 0xf13u: case 0xf14u: case 0xf15u: out = 0u; return true;
    default:
      if ((addr >= 0x3b4u && addr <= 0x3bfu) ||
          (addr >= 0x323u && addr <= 0x33fu) ||
          (addr >= 0xb03u && addr <= 0xb1fu) ||
          (addr >= 0xb83u && addr <= 0xb9fu)) {
        out = 0u;
        return true;
      }
      out = 0u;
      return false;
    }
  }

  void write_csr(uint32_t addr, uint32_t val) {
    switch (addr) {
    case 0x100u: mstatus    = (mstatus & ~0x000c0122u) | (val & 0x000c0122u); break;
    case 0x104u: mie        = (mie & ~mideleg) | (val & mideleg & 0x00000aaau); break;
    case 0x105u: stvec      = (val & ~3u) | (val & 1u); break;
    case 0x106u: scounteren = val & 7u; break;
    case 0x140u: sscratch   = val; break;
    case 0x141u: sepc       = val & ~1u; break;
    case 0x142u: scause     = val; break;
    case 0x143u: stval      = val; break;
    case 0x144u: if (mideleg & 2u) mip_sw = (mip_sw & ~2u) | (val & 2u); break;
    case 0x180u: satp       = (val & 0x803fffffu); break;
    case 0x300u: {
      uint32_t mpp = (val >> 11) & 3u;
      if (mpp == 2u) mpp = 0u;
      mstatus = ((val & 0x007e19aau) & ~0x1800u) | (mpp << 11);
      break;
    }
    case 0x302u: medeleg    = val & 0x0000b3ffu; break;
    case 0x303u: mideleg    = val & 0x00000222u; break;
    case 0x304u: mie        = val & 0x00000aaau; break;
    case 0x305u: mtvec      = (val & ~3u) | (val & 1u); break;
    case 0x306u: mcounteren = val & 7u; break;
    case 0x340u: mscratch   = val; break;
    case 0x341u: mepc       = val & ~1u; break;
    case 0x342u: mcause     = val; break;
    case 0x343u: mtval      = val; break;
    case 0x344u: mip_sw     = val & 0x00000222u; break;
    case 0x3a0u: pmpcfg0    = val; break;
    case 0x3b0u: pmpaddr[0] = val; break;
    case 0x3b1u: pmpaddr[1] = val; break;
    case 0x3b2u: pmpaddr[2] = val; break;
    case 0x3b3u: pmpaddr[3] = val; break;
    default: break;
    }
  }
};

#endif // EXN_DIFFTEST_HPP
