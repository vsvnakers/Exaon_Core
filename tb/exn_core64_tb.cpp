#include "Vexn_core64.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <random>
#include <vector>

constexpr uint64_t base = 0x100000000ULL;
static std::vector<uint8_t> mem(128 * 1024);
static Vexn_core64 dut;

static void check(bool ok, const char *what) {
    if (!ok) {
        std::fprintf(stderr, "%s at PC %llx\n", what, (unsigned long long)dut.pc);
        std::exit(1);
    }
}
static uint64_t read_mem(uint64_t addr, unsigned len) {
    check(addr - base <= mem.size() - len, "address outside RAM");
    uint64_t v = 0;
    for (unsigned j = 0; j < len; ++j)
        v |= uint64_t(mem[addr - base + j]) << (8*j);
    return v;
}
static void tick() {
    dut.clk = 1;
    dut.eval();
    dut.clk = 0;
    dut.eval();
}
static unsigned run(unsigned seed, unsigned cause, bool enable_pairs=true) {
    std::mt19937 random(seed);
    dut.rst = 1;
    dut.clk = 0;
    dut.eval();
    tick();
    dut.rst = 0;
    dut.pair_ok = enable_pairs;
    unsigned pairs = 0, retired = 0, cycles = 0;
    bool stalled = false;
    uint64_t addr = 0, value = 0;
    unsigned mask = 0;
    for (; cycles < 500000 && !dut.halted; ++cycles) {
        dut.fetch_ready = !seed || random()%3;
        dut.data_ready = !seed || random()%4 == 0;
        dut.fetch_data = read_mem(dut.pc,8);
        dut.eval();
        pairs += dut.dual;
        retired += dut.retire + dut.dual;
        if (stalled)
            check(dut.data_valid && addr == dut.data_addr && mask == dut.data_wstrb &&
                  value == dut.data_wdata, "unstable request");
        stalled = dut.data_valid && !dut.data_ready;
        if (dut.data_valid) {
            check(cause == 11, "faulting access reached memory");
            addr = dut.data_addr;
            value = dut.data_wdata;
            mask = dut.data_wstrb;
            uint64_t beat = addr & ~7ULL;
            dut.data_rdata = read_mem(beat,8);
            dut.eval();
            if (dut.data_ready)
                for (unsigned j = 0; j < 8; ++j)
                    if (mask & (1u << j)) mem[beat-base+j] = value >> (8*j);
        }
        tick();
    }
    for (int i=0; i<4; i++) {
        pairs += dut.dual;
        retired += dut.retire + dut.dual;
        tick();
    }
    check(cause!=11 || (pairs>0)==enable_pairs, "unexpected dual retirement");
    check(dut.halted && dut.cause == cause && (cause != 11 || dut.debug_a0 == 1), "timeout or incorrect trap");
    if (cause==11)
        std::printf("seed=%u width=%u cycles_to_ecall=%u retired=%u pairs=%u\n",
                    seed,1+enable_pairs,cycles,retired,pairs);
    return retired;
}
int main(int argc, char **argv) {
    check(argc == 3, "expected program.bin signature.bin");
    std::ifstream image(argv[1], std::ios::binary);
    std::ifstream oracle(argv[2], std::ios::binary);
    std::vector<uint8_t> ref(16384);
    oracle.read((char*)ref.data(),ref.size());
    check(oracle.good() && oracle.peek() == EOF, "invalid signature");
    unsigned reference_retired=0;
    for (auto seed : {0,1,7,42}) for (bool pair : {false,true}) {
        std::fill(mem.begin(),mem.end(),0);
        image.clear();
        image.seekg(0);
        image.read((char*)mem.data(),65536);
        check(image.gcount() > 0 && image.peek() == EOF, "invalid program");
        auto count=run(seed,11,pair);
        if (!reference_retired) reference_retired=count;
        check(count==reference_retired,"retirement count changed with pairing or stalls");
        for (size_t i = 0; i < ref.size(); ++i) {
            if (mem[65536+i] != ref[i]) {
                std::fprintf(stderr,"seed %d mismatch at word %zu: %02x vs %02x\n",
                             seed,i/8,mem[65536+i],ref[i]);
                return 1;
            }
        }
    }
    const uint32_t traps[] = {0x00000000,0x0200101b,0x00103003,0x000030a3,0x00100073};
    const unsigned causes[] = {2,2,4,6,3};
    for (unsigned i = 0; i < 5; ++i) {
        for (int j = 0; j < 4; ++j) mem[j] = traps[i] >> (8*j);
        run(7,causes[i]);
    }
    puts("PASS RV64 signature 2048 words x 4 seeds x 2 widths, high addresses and 5 traps");
}
