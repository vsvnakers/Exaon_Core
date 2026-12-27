#include "Vexn_core_tb.h"
#include "exn_difftest.hpp"
#include "verilated.h"
#if VM_TRACE
#include "verilated_vcd_c.h"
#endif
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

static std::string get_plusarg(const char *key) {
  const char *match = Verilated::commandArgsPlusMatch(key);
  if (!match || match[0] == '\0')
    return "";
  const char *eq = std::strchr(match, '=');
  return (eq && eq[1] != '\0') ? std::string(eq + 1) : "";
}

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);

  const std::string hex_file  = get_plusarg("HEX=");
  const std::string seed_str  = get_plusarg("SEED=");
  const std::string diff_str  = get_plusarg("DIFFTEST=");
  const int seed              = seed_str.empty() ? 0 : std::atoi(seed_str.c_str());
  const bool enable_difftest  = diff_str.empty() ? true : (std::atoi(diff_str.c_str()) != 0);

  // Select directed checks by program basename.
  const char *base = std::strrchr(hex_file.c_str(), '/');
  const char *name = base ? (base + 1) : hex_file.c_str();

  const bool check_fence = std::strcmp(name, "test_fence.hex") == 0;
  ExnGoldenIss iss;
  if (enable_difftest) {
    if (hex_file.empty() || !iss.load_hex(hex_file)) {
      std::fprintf(stderr, "FAIL difftest: unable to load hex '%s'\n", hex_file.c_str());
      return 1;
    }
  }

  Vexn_core_tb tb;

#if VM_TRACE
  Verilated::traceEverOn(true);
  VerilatedVcdC tfp;
  tb.trace(&tfp, 99);
  std::string wave_file = get_plusarg("VCD=");
  if (wave_file.empty())
    wave_file = "wave.vcd";
  tfp.open(wave_file.c_str());
  vluint64_t sim_time = 0;
#endif

  auto step = [&]() {
    tb.clk = 0;
    tb.eval();
#if VM_TRACE
    tfp.dump(sim_time++);
#endif
    tb.clk = 1;
    tb.eval();
#if VM_TRACE
    tfp.dump(sim_time++);
#endif
  };

  tb.clk   = 0;
  tb.rst_n = 0;
  for (int i = 0; i < 4; ++i)
    step();
  tb.rst_n = 1;

  uint64_t cycles          = 0;
  uint64_t dual = 0, dual_branches = 0;
  uint64_t retired         = 0;
  uint64_t traps           = 0;
  uint64_t ic_hits         = 0;
  uint64_t ic_misses       = 0;
  uint64_t dc_hits         = 0;
  uint64_t dc_misses       = 0;
  uint64_t br_resolved     = 0;
  uint64_t br_mispred      = 0;
  uint64_t issue[8] = {};
  uint64_t mul_pairs = 0, load_bypasses = 0;
  uint64_t scans = 0, flushes = 0, fences = 0, writes = 0;
  bool     difftest_failed = false;

  while (!tb.done && !Verilated::gotFinish()) {
    step();
    if (tb.done)
      break;

    ++cycles;
    ++issue[tb.perf_issue_o];
    mul_pairs += tb.perf_mul_pair_o;
    load_bypasses += tb.perf_load_bypass_o;
    scans += tb.perf_scan_o;
    flushes += tb.perf_flush_o;
    writes += tb.perf_write_o;
    if (check_fence && tb.perf_flush_o && flushes >= 3) {
      const unsigned expected_a = flushes < 5 ? 123 : 456;
      if (tb.fence_ram_a_o != expected_a || tb.fence_ram_b_o != 456) {
        std::fprintf(stderr, "FAIL fence writeback seed=%d flush=%llu RAM=%u,%u\n",
                     seed, static_cast<unsigned long long>(flushes),
                     tb.fence_ram_a_o, tb.fence_ram_b_o);
        return 1;
      }
    }
    if (tb.perf_icache_hit_o)      ++ic_hits;
    if (tb.perf_icache_miss_o)     ++ic_misses;
    if (tb.perf_dcache_hit_o)      ++dc_hits;
    if (tb.perf_dcache_miss_o)     ++dc_misses;
    if (tb.perf_branch_resolved_o) ++br_resolved;
    if (tb.perf_branch_mispred_o)  ++br_mispred;

    // Step the reference in program order, once for each committed slot.
    for (unsigned lane = 0; lane < 2; ++lane) {
      if (!(lane ? tb.retire2_valid_o : tb.retire_valid_o)) continue;
      if (lane) ++dual;

      const auto dut_pc = lane ? tb.retire2_pc_o : tb.retire_pc_o;
      const auto dut_inst = lane ? tb.retire2_inst_o : tb.retire_inst_o;
      const auto dut_wen = lane ? tb.retire2_wen_o : tb.retire_wen_o;
      const auto dut_wdata = lane ? tb.retire2_wdata_o : tb.retire_wdata_o;
      const auto dut_rd = lane ? tb.retire2_rd_o : tb.retire_rd_o;
      const auto dut_ebreak = lane ? false : tb.retire_ebreak_o;
      if (lane && ((dut_inst & 0x7f) == 0x63 || (dut_inst & 0xc003) == 0xc001))
        ++dual_branches;
      ++retired;
      if ((dut_inst & 0x7f) == 0x0f) ++fences;
      if (enable_difftest) {
        ExnGoldenIss::StepResult ref = iss.step();
        if (ref.trapped) {
          std::fprintf(stderr,
                       "DIFFTEST FAIL %s seed=%d: DUT retired pc=0x%08x inst=0x%08x, "
                       "but REF trapped cause=%u\n",
                       hex_file.c_str(), seed, dut_pc, dut_inst,
                       ref.trap_cause);
          difftest_failed = true;
          break;
        }
        if (ref.pc != dut_pc || ref.inst != dut_inst) {
          std::fprintf(stderr,
                       "DIFFTEST FAIL %s seed=%d: PC/INST mismatch: "
                       "DUT(pc=0x%08x inst=0x%08x) != REF(pc=0x%08x inst=0x%08x)\n",
                       hex_file.c_str(), seed, dut_pc, dut_inst,
                       ref.pc, ref.inst);
          difftest_failed = true;
          break;
        }
        if (ref.is_ebreak != bool(dut_ebreak)) {
          std::fprintf(stderr,
                       "DIFFTEST FAIL %s seed=%d: EBREAK mismatch at pc=0x%08x\n",
                       hex_file.c_str(), seed, dut_pc);
          difftest_failed = true;
          break;
        }
        if (ref.wen != bool(dut_wen)) {
          std::fprintf(stderr,
                       "DIFFTEST FAIL %s seed=%d: WEN mismatch at pc=0x%08x "
                       "(DUT=%u REF=%u)\n",
                       hex_file.c_str(), seed, dut_pc,
                       unsigned(dut_wen), unsigned(ref.wen));
          difftest_failed = true;
          break;
        }
        if (ref.wen) {
          if (ref.rd != dut_rd) {
            std::fprintf(stderr,
                         "DIFFTEST FAIL %s seed=%d: RD mismatch at pc=0x%08x "
                         "(DUT=x%u REF=x%u)\n",
                         hex_file.c_str(), seed, dut_pc,
                         unsigned(dut_rd), unsigned(ref.rd));
            difftest_failed = true;
            break;
          }
          if (ref.mmio_sync) {
            iss.sync_reg(ref.rd, dut_wdata);
          } else if (ref.wdata != dut_wdata) {
            std::fprintf(stderr,
                         "DIFFTEST FAIL %s seed=%d: WDATA mismatch at pc=0x%08x x%u "
                         "(DUT=0x%08x REF=0x%08x)\n",
                         hex_file.c_str(), seed, dut_pc, unsigned(ref.rd),
                         dut_wdata, ref.wdata);
            difftest_failed = true;
            break;
          }
        }
        if (ref.is_ebreak && iss.regs[10] != tb.debug_a0_o) {
          std::fprintf(stderr,
                       "DIFFTEST FAIL %s seed=%d: a0 mismatch on EBREAK "
                       "(DUT=0x%08x REF=0x%08x)\n",
                       hex_file.c_str(), seed, tb.debug_a0_o, iss.regs[10]);
          difftest_failed = true;
          break;
        }
      }
    }

    if (difftest_failed) break;
    if (tb.retire_trap_o) {
      ++traps;
      if (enable_difftest) {
        if (tb.retire_irq_o) {
          if (iss.pc != tb.retire_trap_pc_o) {
            std::fprintf(stderr,
                         "DIFFTEST FAIL %s seed=%d: IRQ EPC mismatch "
                         "(DUT=0x%08x REF=0x%08x)\n",
                         hex_file.c_str(), seed, tb.retire_trap_pc_o, iss.pc);
            difftest_failed = true;
            break;
          }
          iss.take_irq(tb.retire_trap_cause_o);
        } else {
          ExnGoldenIss::StepResult ref = iss.step();
          if (!ref.trapped || ref.pc != tb.retire_trap_pc_o ||
              ref.trap_cause != tb.retire_trap_cause_o) {
            std::fprintf(stderr,
                         "DIFFTEST FAIL %s seed=%d: EXC mismatch "
                         "DUT(epc=0x%08x cause=%u) != REF(trapped=%u epc=0x%08x cause=%u)\n",
                         hex_file.c_str(), seed, tb.retire_trap_pc_o,
                         tb.retire_trap_cause_o, unsigned(ref.trapped), ref.pc,
                         ref.trap_cause);
            difftest_failed = true;
            break;
          }
        }
      }
    }
  }

#if VM_TRACE
  tfp.close();
#endif

  if (difftest_failed || !tb.done || !tb.pass)
    return 1;

  const double ipc = cycles ? (double(retired) / double(cycles)) : 0.0;
  const uint64_t ic_tot = ic_hits + ic_misses;
  const double ic_pct = ic_tot ? (100.0 * double(ic_hits) / double(ic_tot)) : 0.0;
  const uint64_t dc_tot = dc_hits + dc_misses;
  const double dc_pct = dc_tot ? (100.0 * double(dc_hits) / double(dc_tot)) : 0.0;
  const uint64_t br_ok = br_resolved - br_mispred;
  const double br_pct = br_resolved ? (100.0 * double(br_ok) / double(br_resolved)) : 100.0;

  if (std::strcmp(name, "test_dual.hex") == 0 && (!dual_branches || dual == dual_branches)) {
    std::fprintf(stderr, "FAIL test_dual seed=%d missing lane 2 ALU or branch\n", seed);
    return 1;
  }
  if (std::strcmp(name, "test_scoreboard.hex") == 0 && (!mul_pairs || !load_bypasses)) {
    std::fprintf(stderr, "FAIL scoreboard seed=%d missing consecutive MUL or load bypass\n", seed);
    return 1;
  }
  if (scans != fences || flushes != fences ||
      (check_fence && (fences != 6 || writes != 3 || !issue[4]))) {
    std::fprintf(stderr, "FAIL %s seed=%d fences=%llu scans=%llu flushes=%llu writes=%llu\n",
                 name, seed, (unsigned long long)fences, (unsigned long long)scans,
                 (unsigned long long)flushes, (unsigned long long)writes);
    return 1;
  }

  std::printf("PASS %-20s seed=%-2d cyc=%-6llu ret=%-5llu ipc=%.3f "
              "ic=%llu/%llu(%.1f%%) dc=%llu/%llu(%.1f%%) br=%llu/%llu(%.1f%%) diff=%s",
              name, seed,
              static_cast<unsigned long long>(cycles),
              static_cast<unsigned long long>(retired),
              ipc,
              static_cast<unsigned long long>(ic_hits),
              static_cast<unsigned long long>(ic_tot), ic_pct,
              static_cast<unsigned long long>(dc_hits),
              static_cast<unsigned long long>(dc_tot), dc_pct,
              static_cast<unsigned long long>(br_ok),
              static_cast<unsigned long long>(br_resolved), br_pct,
              enable_difftest ? "OK" : "OFF");
  const char *labels[] = {"issued", "redirect", "mem_wait", "muldiv_wait",
                          "fence_wait", "raw_wait", "control_wait", "id_empty"};
  for (int i = 0; i < 8; ++i)
    std::printf(" %s=%llu", labels[i], static_cast<unsigned long long>(issue[i]));
  std::printf(" dual=%llu", static_cast<unsigned long long>(dual));
  std::printf(" mul_pairs=%llu load_bypasses=%llu",
              static_cast<unsigned long long>(mul_pairs),
              static_cast<unsigned long long>(load_bypasses));
  std::printf(" flushes=%llu axi_writes=%llu traps=%llu\n",
              static_cast<unsigned long long>(flushes), static_cast<unsigned long long>(writes),
              static_cast<unsigned long long>(traps));
  return 0;
}
