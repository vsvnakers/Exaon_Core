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

  uint32_t pc       = MEM_BASE;
  uint32_t regs[32] = {};
  uint32_t mstatus  = 0x00001800u;
  uint32_t mie      = 0u;
  uint32_t mtvec    = 0u;
  uint32_t mscratch = 0u;
  uint32_t mepc     = 0u;
  uint32_t mcause   = 0u;
  uint32_t mtval    = 0u;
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
    pc = MEM_BASE;
    for (uint32_t &r : regs)
      r = 0;
    mstatus  = 0x00001800u;
    mie      = 0u;
    mtvec    = 0u;
    mscratch = 0u;
    mepc     = 0u;
    mcause   = 0u;
    mtval    = 0u;
    return true;
  }

  void take_irq(uint32_t cause) {
    mepc   = pc & ~3u;
    mcause = cause;
    mtval  = 0u;
    uint32_t mie_bit = (mstatus >> 3) & 1u;
    mstatus = (mstatus & ~0x1888u) | (mie_bit << 7) | 0x1800u;
    pc = mtvec;
  }

  void sync_reg(uint8_t rd, uint32_t val) {
    if (rd != 0)
      regs[rd] = val;
  }

  StepResult step() {
    StepResult res;
    res.pc = pc;
    uint32_t inst = read_word_raw(pc);
    res.inst = inst;

    const uint32_t opcode = inst & 0x7fu;
    const uint8_t  rd     = static_cast<uint8_t>((inst >> 7) & 0x1fu);
    const uint32_t funct3 = (inst >> 12) & 0x7u;
    const uint8_t  rs1    = static_cast<uint8_t>((inst >> 15) & 0x1fu);
    const uint8_t  rs2    = static_cast<uint8_t>((inst >> 20) & 0x1fu);
    const uint32_t funct7 = (inst >> 25) & 0x7fu;

    const uint32_t v1 = regs[rs1];
    const uint32_t v2 = regs[rs2];
    uint32_t next_pc  = pc + 4u;

    auto trap = [&](uint32_t cause, uint32_t tval) -> StepResult {
      res.trapped    = true;
      res.trap_cause = cause;
      res.trap_tval  = tval;
      mepc   = pc & ~3u;
      mcause = cause;
      mtval  = tval;
      uint32_t mie_bit = (mstatus >> 3) & 1u;
      mstatus = (mstatus & ~0x1888u) | (mie_bit << 7) | 0x1800u;
      pc = mtvec;
      return res;
    };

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
      if (target & 2u)
        return trap(0u, target);
      commit_rd(rd, pc + 4u);
      next_pc = target;
      break;
    }
    case 0x67: { // JALR
      if (funct3 != 0u)
        return trap(2u, inst);
      uint32_t imm = sext((inst >> 20) & 0xfffu, 12);
      uint32_t target = (v1 + imm) & ~1u;
      if (target & 2u)
        return trap(0u, target);
      commit_rd(rd, pc + 4u);
      next_pc = target;
      break;
    }
    case 0x63: { // BRANCH
      if (funct3 == 2u || funct3 == 3u)
        return trap(2u, inst);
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
      if (taken) {
        uint32_t target = pc + sext(imm, 13);
        if (target & 2u)
          return trap(0u, target);
        next_pc = target;
      }
      break;
    }
    case 0x03: { // LOAD
      if (funct3 != 0u && funct3 != 1u && funct3 != 2u && funct3 != 4u && funct3 != 5u)
        return trap(2u, inst);
      uint32_t addr = v1 + sext((inst >> 20) & 0xfffu, 12);
      if (((funct3 == 1u || funct3 == 5u) && (addr & 1u)) ||
          (funct3 == 2u && (addr & 3u)))
        return trap(4u, addr);
      if ((addr >> 16) == CLINT_HI) {
        res.mmio_sync = true;
        commit_rd(rd, 0u);
        break;
      }
      uint32_t word = read_word_raw(addr & ~3u);
      uint32_t shifted = word >> ((addr & 3u) * 8u);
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
        return trap(2u, inst);
      uint32_t imm = (((inst >> 25) & 0x7fu) << 5) | ((inst >> 7) & 0x1fu);
      uint32_t addr = v1 + sext(imm, 12);
      if ((funct3 == 1u && (addr & 1u)) || (funct3 == 2u && (addr & 3u)))
        return trap(6u, addr);
      if ((addr >> 16) != CLINT_HI) {
        uint32_t mask = (funct3 == 0u) ? (0x1u << (addr & 3u)) :
                        (funct3 == 1u) ? (0x3u << (addr & 3u)) : 0xfu;
        uint32_t wdata = v2 << ((addr & 3u) * 8u);
        write_word_masked(addr & ~3u, wdata, mask);
      }
      break;
    }
    case 0x13: { // OP-IMM
      uint32_t imm = sext((inst >> 20) & 0xfffu, 12);
      uint32_t shamt = (inst >> 20) & 0x1fu;
      uint32_t val = 0u;
      switch (funct3) {
      case 0: val = v1 + imm; break;
      case 1:
        if (funct7 != 0u)
          return trap(2u, inst);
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
          return trap(2u, inst);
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
        case 4: // DIV
          if (v2 == 0u) val = 0xffffffffu;
          else if (v1 == 0x80000000u && v2 == 0xffffffffu) val = 0x80000000u;
          else val = static_cast<uint32_t>(int32_t(v1) / int32_t(v2));
          break;
        case 5: // DIVU
          val = (v2 == 0u) ? 0xffffffffu : (v1 / v2);
          break;
        case 6: // REM
          if (v2 == 0u) val = v1;
          else if (v1 == 0x80000000u && v2 == 0xffffffffu) val = 0u;
          else val = static_cast<uint32_t>(int32_t(v1) % int32_t(v2));
          break;
        case 7: // REMU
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
      } else if (funct7 == 0x20u && (funct3 == 0u || funct3 == 5u)) {
        val = (funct3 == 0u)
                  ? (v1 - v2)
                  : static_cast<uint32_t>(static_cast<int32_t>(v1) >> (v2 & 0x1fu));
      } else {
        return trap(2u, inst);
      }
      commit_rd(rd, val);
      break;
    }
    case 0x0f: { // FENCE / FENCE.I
      if (funct3 != 0u && funct3 != 1u)
        return trap(2u, inst);
      break;
    }
    case 0x73: { // SYSTEM / CSR
      if (funct3 == 0u) {
        if (inst == 0x00000073u) { // ECALL
          return trap(11u, 0u);
        } else if (inst == 0x00100073u) { // EBREAK
          res.is_ebreak = true;
        } else if (inst == 0x30200073u) { // MRET
          uint32_t mpie = (mstatus >> 7) & 1u;
          mstatus = (mstatus & ~0x1888u) | (mpie << 3) | (1u << 7) | 0x1800u;
          next_pc = mepc;
        } else if (inst == 0x10500073u) { // WFI
          // Treat as NOP
        } else {
          return trap(2u, inst);
        }
      } else if (funct3 != 4u) {
        const uint32_t csr_addr = (inst >> 20) & 0xfffu;
        const uint32_t op       = funct3 & 3u; // 1=RW, 2=RS, 3=RC
        const bool write_intent = (op == 1u) || (rs1 != 0u);
        uint32_t csr_val = 0u;
        bool valid = read_csr(csr_addr, csr_val);
        if (!valid || (((csr_addr >> 10) == 3u) && write_intent))
          return trap(2u, inst);
        if (csr_addr == 0x344u)
          res.mmio_sync = true; // mip reflects async timer_irq
        const uint32_t src = (funct3 & 4u) ? uint32_t(rs1) : v1;
        uint32_t next_csr = csr_val;
        if (op == 1u) next_csr = src;
        else if (op == 2u) next_csr = csr_val | src;
        else if (op == 3u) next_csr = csr_val & ~src;
        if (write_intent)
          write_csr(csr_addr, next_csr);
        commit_rd(rd, csr_val);
      } else {
        return trap(2u, inst);
      }
      break;
    }
    default:
      return trap(2u, inst);
    }

    pc = next_pc;
    return res;
  }

private:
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

  bool read_csr(uint32_t addr, uint32_t &out) const {
    switch (addr) {
    case 0x300u: out = mstatus; return true;
    case 0x301u: out = 0x40001100u; return true;
    case 0x304u: out = mie; return true;
    case 0x305u: out = mtvec; return true;
    case 0x340u: out = mscratch; return true;
    case 0x341u: out = mepc; return true;
    case 0x342u: out = mcause; return true;
    case 0x343u: out = mtval; return true;
    case 0x344u: out = 0u; return true;
    case 0xf11u:
    case 0xf12u:
    case 0xf13u:
    case 0xf14u: out = 0u; return true;
    default: out = 0u; return false;
    }
  }

  void write_csr(uint32_t addr, uint32_t val) {
    switch (addr) {
    case 0x300u: mstatus  = (val & 0x00000088u) | 0x00001800u; break;
    case 0x304u: mie      = val & 0x00000080u; break;
    case 0x305u: mtvec    = val & ~3u; break;
    case 0x340u: mscratch = val; break;
    case 0x341u: mepc     = val & ~3u; break;
    case 0x342u: mcause   = val; break;
    case 0x343u: mtval    = val; break;
    default: break;
    }
  }
};

#endif // EXN_DIFFTEST_HPP
