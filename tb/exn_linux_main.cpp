#ifdef EXN_SOC
#include "Vexn_linux_soc_tb.h"
using LinuxTop = Vexn_linux_soc_tb;
#else
#include "Vexn_axi4_top.h"
using LinuxTop = Vexn_axi4_top;
#endif
#include "verilated.h"
#include <chrono>
#include <thread>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <queue>
#include <string>
#include <vector>

static constexpr uint32_t RAM_BASE     = 0x80000000u;
static constexpr uint32_t RAM_SIZE     = 64u * 1024u * 1024u; // 64 MB
static constexpr uint32_t RAM_WORDS    = RAM_SIZE / 4u;
static constexpr uint32_t FINISHER_ADDR = 0x00100000u;

static bool load_binary(std::vector<uint32_t> &ram, const std::string &path, uint32_t paddr) {
  if (paddr < RAM_BASE || paddr >= RAM_BASE + RAM_SIZE) {
    std::fprintf(stderr, "ERROR: load address 0x%08x outside RAM\n", paddr);
    return false;
  }
  std::ifstream in(path, std::ios::binary | std::ios::ate);
  if (!in) {
    std::fprintf(stderr, "ERROR: cannot open binary '%s'\n", path.c_str());
    return false;
  }
  const std::streamsize sz = in.tellg();
  in.seekg(0, std::ios::beg);
  const uint32_t off = paddr - RAM_BASE;
  if (off + static_cast<uint64_t>(sz) > RAM_SIZE) {
    std::fprintf(stderr, "ERROR: binary '%s' (%lld bytes) overflows 64MB RAM at 0x%08x\n",
                 path.c_str(), static_cast<long long>(sz), paddr);
    return false;
  }
  in.read(reinterpret_cast<char *>(ram.data()) + off, sz);
  std::fprintf(stderr, "[exaon-sim] loaded %-36s (%8lld bytes) -> 0x%08x\n",
               path.c_str(), static_cast<long long>(sz), paddr);
  return true;
}

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);

  std::string bios_path;
  std::string kernel_path;
  std::string dtb_path;
  std::string rx_init;
  std::string trigger_str;
  std::string cmd_str;
  std::string expect_str, display;
#ifdef EXN_SOC
  bool live=false;
  unsigned mode=1, frame_limit=0, frame=0, word=0;
  std::string capture;
#else
  constexpr uint32_t fb_base = 0x41000000;
#endif
  std::vector<uint32_t> pixels(128*80/4);
  auto publish = [&]() {
    const auto tmp = display + ".tmp";
    std::ofstream file(tmp, std::ios::binary);
    file.write(reinterpret_cast<const char*>(pixels.data()), pixels.size()*4);
    file.close();
    if (!file || std::rename(tmp.c_str(), display.c_str())) {
      std::perror("display"); std::exit(2);
    }
  };
  bool trace_traps = false;
  uint32_t bios_addr   = 0x80000000u;
  uint32_t kernel_addr = 0x80400000u;
  uint32_t dtb_addr    = 0x83e00000u;
  uint64_t max_cycles  = 300000000ull;
  bool     verbose_stats = true;

  for (int i = 1; i < argc; ++i) {
    const std::string arg = argv[i];
    if (arg == "--bios" && i + 1 < argc)        bios_path   = argv[++i];
    else if (arg == "--kernel" && i + 1 < argc) kernel_path = argv[++i];
    else if (arg == "--dtb" && i + 1 < argc)    dtb_path    = argv[++i];
    else if (arg == "--bios-addr" && i + 1 < argc)   bios_addr   = std::strtoul(argv[++i], nullptr, 0);
    else if (arg == "--kernel-addr" && i + 1 < argc) kernel_addr = std::strtoul(argv[++i], nullptr, 0);
    else if (arg == "--dtb-addr" && i + 1 < argc)    dtb_addr    = std::strtoul(argv[++i], nullptr, 0);
    else if (arg == "--rx" && i + 1 < argc)          rx_init     = argv[++i];
    else if (arg == "--trigger" && i + 1 < argc)     trigger_str = argv[++i];
    else if (arg == "--cmd" && i + 1 < argc)         cmd_str     = argv[++i];
    else if (arg == "--expect" && i + 1 < argc)      expect_str  = argv[++i];
    else if (arg == "--max-cycles" && i + 1 < argc)  max_cycles  = std::strtoull(argv[++i], nullptr, 0);
#ifdef EXN_SOC
    else if (arg == "--live") live=true;
    else if (arg == "--software") mode &= ~1u;
    else if (arg == "--paced") mode |= 2;
    else if (arg == "--frames" && i+1<argc) frame_limit = std::stoul(argv[++i]);
    else if (arg == "--capture" && i+1<argc) capture = argv[++i];
#endif
    else if (arg == "--display" && i + 1 < argc) display = argv[++i];
    else if (arg == "--trace-traps") trace_traps = true;
    else if (arg == "--quiet")                       verbose_stats = false;
  }

  if (bios_path.empty()) {
    std::fprintf(stderr, "Usage: %s --bios <bin> [--kernel <Image>] [--dtb <dtb>] "
                         "[--trigger <str> --cmd <str>] [--expect <str>] [--max-cycles N]\n",
                 argv[0]);
    return 1;
  }

  std::vector<uint32_t> ram(RAM_WORDS, 0u);
  if (!load_binary(ram, bios_path, bios_addr))
    return 1;
  if (!kernel_path.empty() && !load_binary(ram, kernel_path, kernel_addr))
    return 1;
  if (!dtb_path.empty() && !load_binary(ram, dtb_path, dtb_addr))
    return 1;

  std::queue<uint8_t> rx_queue;
  for (char c : rx_init)
    rx_queue.push(static_cast<uint8_t>(c));

  LinuxTop dut;

  // AXI4 Read slave state
  bool     rd_active  = false;
  uint32_t rd_addr    = 0u;
  uint8_t  rd_rem     = 0u;
  uint8_t  rd_id      = 0u;
  bool     rd_valid_q = false;
  uint32_t rd_data_q  = 0u;
  uint8_t  rd_resp_q  = 0u;
  bool     rd_last_q  = false;

  // AXI4 Write slave state
  bool     aw_have    = false;
  uint32_t aw_addr_q  = 0u;
  uint8_t  aw_rem_q   = 0u;
  uint8_t  aw_id_q    = 0u;
  uint8_t  wr_resp_q  = 0u;
  bool     b_valid_q  = false;
  uint8_t  b_resp_q   = 0u;
  uint8_t  b_id_q     = 0u;

  bool     finisher_stop = false;
  int      finisher_code = 0;

  auto in_ram = [](uint32_t addr) -> bool {
    return (addr >= RAM_BASE) && (addr < (RAM_BASE + RAM_SIZE));
  };

#ifdef EXN_SOC
  dut.keys=0;
  dut.mode=mode;
  std::ofstream trace;
  if (!capture.empty()) trace.open(capture, std::ios::binary);
#endif
  auto drive_inputs = [&]() {
    dut.m_axi_arready = (!rd_active && !rd_valid_q) ? 1 : 0;
    dut.m_axi_rvalid  = rd_valid_q ? 1 : 0;
    dut.m_axi_rdata   = rd_data_q;
    dut.m_axi_rresp   = rd_resp_q;
    dut.m_axi_rlast   = rd_last_q ? 1 : 0;
    dut.m_axi_rid     = rd_id;

    dut.m_axi_awready = (!aw_have && !b_valid_q) ? 1 : 0;
    dut.m_axi_wready  = (aw_have && !b_valid_q) ? 1 : 0;
    dut.m_axi_bvalid  = b_valid_q ? 1 : 0;
    dut.m_axi_bresp   = b_resp_q;
    dut.m_axi_bid     = b_id_q;

    dut.uart_rx_valid = rx_queue.empty() ? 0 : 1;
    dut.uart_rx_data  = rx_queue.empty() ? 0 : rx_queue.front();
  };

  auto tick = [&]() {
    drive_inputs();
    dut.clk = 0;
    dut.eval();

    // Capture AXI master handshake signals BEFORE posedge
    const bool ar_hs   = dut.m_axi_arvalid && dut.m_axi_arready;
    const uint32_t ar_a = dut.m_axi_araddr;
    const uint8_t  ar_l = dut.m_axi_arlen;
    const uint8_t  ar_i = dut.m_axi_arid;
    const bool r_hs    = rd_valid_q && dut.m_axi_rready;

    const bool aw_hs   = dut.m_axi_awvalid && dut.m_axi_awready;
    const uint32_t aw_a = dut.m_axi_awaddr;
    const uint8_t  aw_l = dut.m_axi_awlen;
    const uint8_t  aw_i = dut.m_axi_awid;
    const bool w_hs    = dut.m_axi_wvalid && dut.m_axi_wready;
    const uint32_t w_d = dut.m_axi_wdata;
    const uint8_t  w_s = dut.m_axi_wstrb;
    const bool w_last  = dut.m_axi_wlast;
    const bool b_hs    = b_valid_q && dut.m_axi_bready;
    const bool rx_hs   = !rx_queue.empty() && dut.uart_rx_ready;

    dut.clk = 1;
    dut.eval();

    if (dut.rst_n) {
      if (rx_hs)
        rx_queue.pop();

      // Update AXI Read slave
      if (r_hs)
        rd_valid_q = false;
      if (ar_hs) {
        rd_active = true;
        rd_addr   = ar_a;
        rd_rem    = ar_l;
        rd_id     = ar_i;
      } else if (rd_active && !rd_valid_q) {
        rd_valid_q = true;
#ifndef EXN_SOC
        // Keep the standalone Verilog CPU simulator's software-only device.
        if (!display.empty() && (rd_addr == fb_base+0x3004 || rd_addr == fb_base+0x3008)) {
          unsigned key=0;
          if (rd_addr == fb_base+0x3004) std::ifstream(display+".key") >> key;
          rd_data_q=key;
          rd_resp_q=0;
        } else
#endif
        if (in_ram(rd_addr)) {
          rd_data_q = ram[(rd_addr - RAM_BASE) >> 2];
          rd_resp_q = 0u;
        } else if ((rd_addr & ~0xfffu) == FINISHER_ADDR) {
          rd_data_q = 0u;
          rd_resp_q = 0u;
        } else {
          rd_data_q = 0u;
          rd_resp_q = 2u; // SLVERR
        }
        rd_last_q = (rd_rem == 0u);
        if (rd_rem == 0u) {
          rd_active = false;
        } else {
          --rd_rem;
          rd_addr += 4u;
        }
      }

      // Update AXI Write slave
      if (b_hs)
        b_valid_q = false;
      if (aw_hs) {
        aw_have   = true;
        aw_addr_q = aw_a;
        aw_rem_q  = aw_l;
        aw_id_q   = aw_i;
        wr_resp_q = 0u;
      }
      if (w_hs) {
#ifndef EXN_SOC
        if (!display.empty() && aw_addr_q-fb_base < pixels.size()*4 && w_s==15) {
          pixels[(aw_addr_q-fb_base)/4]=w_d;
        } else if (!display.empty() && aw_addr_q==fb_base+0x3000 && w_s==15) {
          publish();
        } else
#endif
        if (in_ram(aw_addr_q)) {
          uint32_t &slot = ram[(aw_addr_q - RAM_BASE) >> 2];
          if (w_s & 1u) slot = (slot & 0xffffff00u) | (w_d & 0x000000ffu);
          if (w_s & 2u) slot = (slot & 0xffff00ffu) | (w_d & 0x0000ff00u);
          if (w_s & 4u) slot = (slot & 0xff00ffffu) | (w_d & 0x00ff0000u);
          if (w_s & 8u) slot = (slot & 0x00ffffffu) | (w_d & 0xff000000u);
        } else if ((aw_addr_q & ~0xfffu) == FINISHER_ADDR) {
          const uint32_t code = w_d & 0xffffu;
          if (code == 0x5555u) {
            finisher_stop = true;
            finisher_code = 0;
          } else if (code == 0x3333u) {
            finisher_stop = true;
            finisher_code = static_cast<int>((w_d >> 16) ? (w_d >> 16) : 1u);
          }
        } else {
          wr_resp_q = 2u;
        }

        if (w_last || aw_rem_q == 0u) {
          aw_have   = false;
          b_valid_q = true;
          b_id_q    = aw_id_q;
          b_resp_q  = wr_resp_q;
        } else {
          aw_addr_q += 4u;
          --aw_rem_q;
        }
      }
    }
  };

  dut.rst_n = 0;
  for (int i = 0; i < 8; ++i)
    tick();
  dut.rst_n = 1;

  uint64_t cycles      = 0;
  uint64_t retired     = 0;
  uint64_t ic_hits     = 0;
  uint64_t ic_misses   = 0;
  uint64_t dc_hits     = 0;
  uint64_t dc_misses   = 0;
  uint64_t br_resolved = 0;
  uint64_t br_mispred  = 0;
  uint64_t traps       = 0;

  std::string tx_log;
  bool cmd_sent    = false;
  bool expect_hit  = false;
  const auto t0    = std::chrono::steady_clock::now();

  while (cycles < max_cycles && !Verilated::gotFinish()) {
    tick();
    ++cycles;

    if (dut.retire_valid)         ++retired;
    if (dut.retire2_valid)        ++retired;
#ifdef EXN_SOC
    if (dut.pixel_valid) {
      if (dut.sof != (word==0) || dut.eol != (word%32==31) ||
          dut.eof != (word+1==pixels.size())) {
        std::fprintf(stderr, "invalid raster at %u\n", word);
        return 2;
      }
      pixels[word++]=dut.pixels;
      if (dut.eof) {
        ++frame;
        word=0;
        if (!capture.empty()) {
          trace.write(reinterpret_cast<const char*>(pixels.data()), pixels.size()*4);
          if (!trace) return 2;
        }
        if (!display.empty()) {
          publish();
          // Only the interactive viewer throttles host time. Benchmarks run freely.
          if (live) std::this_thread::sleep_for(std::chrono::milliseconds(35));
          unsigned key=0;
          std::ifstream(display+".key") >> key;
          dut.keys=key;
        }
        if (frame<=4 || frame_limit || (mode&2))
          std::fprintf(stderr,"[raster] %u %llu %llu %u %u\n",frame,
                       (unsigned long long)cycles,(unsigned long long)retired,
                       dut.commands,dut.work_cycles);
        if (frame==frame_limit) { expect_hit=true; break; }
      }
    }
#endif
    if (dut.retire_trap) {
      ++traps;
      if (trace_traps && dut.retire_trap_cause != 9 && traps < 10000)
        std::fprintf(stderr, "trap %08x pc %08x cyc %llu\n", dut.retire_trap_cause,
                     dut.retire_trap_pc, static_cast<unsigned long long>(cycles));
    }
    if (dut.perf_icache_hit)      ++ic_hits;
    if (dut.perf_icache_miss)     ++ic_misses;
    if (dut.perf_dcache_hit)      ++dc_hits;
    if (dut.perf_dcache_miss)     ++dc_misses;
    if (dut.perf_branch_resolved) ++br_resolved;
    if (dut.perf_branch_mispred)  ++br_mispred;

    if (dut.uart_tx_valid) {
      const char ch = static_cast<char>(dut.uart_tx_data);
      std::putchar(ch);
      std::fflush(stdout);
      tx_log.push_back(ch);
      if (tx_log.size() > 65536u)
        tx_log.erase(0, 32768u);

      if (!cmd_sent && !trigger_str.empty() && !cmd_str.empty() &&
          tx_log.find(trigger_str) != std::string::npos) {
        cmd_sent = true;
        for (size_t k = 0; k < cmd_str.size(); ++k) {
          if (cmd_str[k] == '\\' && k + 1 < cmd_str.size() && cmd_str[k + 1] == 'n') {
            rx_queue.push('\n');
            ++k;
          } else {
            rx_queue.push(static_cast<uint8_t>(cmd_str[k]));
          }
        }
      }

      if (!expect_str.empty() && tx_log.find(expect_str) != std::string::npos) {
        expect_hit = true;
        break;
      }
    }

    if (finisher_stop)
      break;

    if (dut.retire_ebreak)
      break;

    if (dut.bus_fault) {
      std::fprintf(stderr, "\n[exaon-sim] BUS FAULT at pc=0x%08x cycles=%llu\n",
                   dut.debug_pc, static_cast<unsigned long long>(cycles));
      return 2;
    }

    if (verbose_stats && (cycles % 10000000ull == 0ull)) {
      const double sec = std::chrono::duration<double>(
                             std::chrono::steady_clock::now() - t0).count();
      const double ipc = cycles ? double(retired) / double(cycles) : 0.0;
      std::fprintf(stderr, "\n[exaon-sim] %.1fs cyc=%lluM ret=%lluM ipc=%.3f pc=0x%08x (%.1f kHz)\n",
                   sec,
                   static_cast<unsigned long long>(cycles / 1000000ull),
                   static_cast<unsigned long long>(retired / 1000000ull),
                   ipc, dut.debug_pc,
                   sec > 0.0 ? (double(cycles) / sec / 1000.0) : 0.0);
    }
  }

  const double sec     = std::chrono::duration<double>(
                             std::chrono::steady_clock::now() - t0).count();
  const double ipc     = cycles ? double(retired) / double(cycles) : 0.0;
  const uint64_t ic_t  = ic_hits + ic_misses;
  const uint64_t dc_t  = dc_hits + dc_misses;
  const uint64_t br_ok = br_resolved - br_mispred;
  const double ic_pct  = ic_t ? 100.0 * double(ic_hits) / double(ic_t) : 0.0;
  const double dc_pct  = dc_t ? 100.0 * double(dc_hits) / double(dc_t) : 0.0;
  const double br_pct  = br_resolved ? 100.0 * double(br_ok) / double(br_resolved) : 100.0;

  std::fprintf(stderr,
               "\n[exaon-sim] DONE time=%.2fs speed=%.1fkHz cyc=%llu ret=%llu ipc=%.3f "
               "traps=%llu ic=%.1f%%(%llu/%llu) dc=%.1f%%(%llu/%llu) br=%.1f%%(%llu/%llu)\n",
               sec, sec > 0.0 ? (double(cycles) / sec / 1000.0) : 0.0,
               static_cast<unsigned long long>(cycles),
               static_cast<unsigned long long>(retired),
               ipc, static_cast<unsigned long long>(traps),
               ic_pct, static_cast<unsigned long long>(ic_hits), static_cast<unsigned long long>(ic_t),
               dc_pct, static_cast<unsigned long long>(dc_hits), static_cast<unsigned long long>(dc_t),
               br_pct, static_cast<unsigned long long>(br_ok), static_cast<unsigned long long>(br_resolved));

  if (expect_hit)
    return 0;
  if (finisher_stop)
    return finisher_code;
  if (dut.retire_ebreak)
    return (dut.debug_a0 == 0u) ? 0 : static_cast<int>(dut.debug_a0);

  std::fprintf(stderr, "[exaon-sim] TIMEOUT after %llu cycles (pc=0x%08x)\n",
               static_cast<unsigned long long>(cycles), dut.debug_pc);
  return 3;
}
