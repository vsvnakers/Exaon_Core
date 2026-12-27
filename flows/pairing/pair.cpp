#include "model.hpp"

using namespace pairing;
namespace {
Policy policies[] = {
    {"alu",0}, {"alu_mul",SECOND_MUL}, {"alu_branch",SECOND_BRANCH},
    {"alu_lsu",SECOND_MEM}, {"steer",STEER}, {"steer_branch",flexible},
    {"steer_3r",flexible|THREE_READS}, {"steer_1w",flexible|ONE_WRITE},
    {"steer_32",flexible|BLOCK4}, {"steer_64",flexible|BLOCK8},
    {"steer_bru",STEER|BRANCH_UNIT},
    {"alu_cond",SECOND_BRANCH|COND_ONLY},
    {"cond_3r",SECOND_BRANCH|COND_ONLY|THREE_READS},
    {"cond_1w",SECOND_BRANCH|COND_ONLY|ONE_WRITE},
    {"cond_32",SECOND_BRANCH|COND_ONLY|BLOCK4},
    {"cond_64",SECOND_BRANCH|COND_ONLY|BLOCK8},
    {"branch_3r",SECOND_BRANCH|THREE_READS}, {"branch_1w",SECOND_BRANCH|ONE_WRITE},
    {"branch_32",SECOND_BRANCH|BLOCK4}, {"branch_64",SECOND_BRANCH|BLOCK8},
    {"shared",broad}, {"dual_mul",broad|SECOND_MUL},
    {"dual_load",broad|TWO_LOADS}, {"wide",broad|SECOND_MUL|TWO_LOADS}
};
unsigned markers, n, bytes_seen, raw, waw, controls;
Op prev;
}

extern "C" void pair_retire(unsigned pc, unsigned x, unsigned bytes) {
    const bool marker = (x & 0xfffff07f) == 0xb0002073;
    // Include the closing read as an unpairable last instruction. This also
    // drains the final pending group in the latency-aware schedule.
    if (markers == 1) {
        Op op = decode(pc, x, bytes);
        if (n) {
            if (prev.writes & op.reads) ++raw;
            if (prev.writes & op.writes) ++waw;
            for (auto &p : policies) p.push(prev, op);
        }
        ++n;
        bytes_seen += bytes;
        controls += op.control();
        prev = op;
    }
    if (marker) ++markers;
}

extern "C" void pair_finish() {
    std::printf("trace n=%u bytes=%u markers=%u raw=%u waw=%u controls=%u\n",
                n, bytes_seen, markers, raw, waw, controls);
    for (auto &p : policies)
        std::printf("pair %s %u %u %u\n", p.name, p.pairs, p.scheduled, p.bubbles);
}
