#pragma once
#include <cstdint>
#include <cstdio>
#include <cstdlib>

namespace pairing {
enum Kind { ALU, LOAD, STORE, MUL, BRANCH, JUMP, SERIAL };
struct Op {
    uint32_t pc, bytes, reads, writes;
    Kind kind;
    uint32_t late() const { return kind == LOAD || kind == MUL ? writes : 0; }
    bool control() const { return kind == BRANCH || kind == JUMP; }
    bool memory() const { return kind == LOAD || kind == STORE; }
};

inline uint32_t reg(unsigned i) { return (1u << (i & 31)) & ~1u; }

inline Op decode(uint32_t pc, uint32_t x, unsigned bytes) {
    const auto a = reg(x >> 15), b = reg(x >> 20), d = reg(x >> 7);
    switch (x & 127) {
        case 0x37: case 0x17: return {pc, bytes, 0, d, ALU};
        case 0x13: return {pc, bytes, a, d, ALU};
        case 0x33:
            return {pc, bytes, a | b, d, (x >> 25) != 1 ? ALU :
                    (x & 0x4000) ? SERIAL : MUL};
        case 0x03: return {pc, bytes, a, d, LOAD};
        case 0x23: return {pc, bytes, a | b, 0, STORE};
        case 0x63: return {pc, bytes, a | b, 0, BRANCH};
        case 0x6f: return {pc, bytes, 0, d, JUMP};
        case 0x67: return {pc, bytes, a, d, JUMP};
        case 0x73: case 0x0f: case 0x2f: return {pc, bytes, 0, 0, SERIAL};
        default: std::fprintf(stderr, "Unknown instruction %x at %x\n", x, pc); std::abort();
    }
}

enum Feature : unsigned {
    SECOND_MUL=1, SECOND_MEM=2, SECOND_BRANCH=4, STEER=8,
    TWO_LOADS=16, THREE_READS=32, ONE_WRITE=64, BLOCK4=128, BLOCK8=256,
    SHARED_MUL=512, BRANCH_UNIT=1024, COND_ONLY=2048
};

inline bool legal(const Op &a, const Op &b, unsigned f) {
    if (a.kind == SERIAL || b.kind == SERIAL || a.control() ||
        b.pc != a.pc + a.bytes || (a.writes & (b.reads | b.writes))) return false;
    if ((f & BLOCK4) && (a.pc >> 2) != ((b.pc+b.bytes-1) >> 2)) return false;
    if ((f & BLOCK8) && (a.pc >> 3) != ((b.pc+b.bytes-1) >> 3)) return false;
    if ((f & THREE_READS) && __builtin_popcount(a.reads | b.reads) > 3) return false;
    if ((f & ONE_WRITE) && a.writes && b.writes) return false;
    if (b.kind == ALU) return true;
    // Preserve program order when steering either instruction to the simple ALU.
    if ((f & STEER) && a.kind == ALU && !b.control()) return true;
    if (b.control()) {
        if ((f & COND_ONLY) && b.kind == JUMP) return false;
        return (f & BRANCH_UNIT) || ((f & SECOND_BRANCH) && (!(f & STEER) || a.kind == ALU));
    }
    if (b.kind == MUL) return (f & SECOND_MUL) || ((f & SHARED_MUL) && a.kind != MUL);
    if (b.memory() && !a.memory()) return f & SECOND_MEM;
    return (f & TWO_LOADS) && a.kind == LOAD && b.kind == LOAD;
}

// Two schedules per policy. Greedy left-to-right maximizes disjoint adjacent
// pairs on a path. The second schedule also tracks previous-group late results.
struct Policy {
    const char *name;
    unsigned flags;
    bool free_slot = true, pending = true;
    unsigned pairs = 0, scheduled = 0, bubbles = 0;
    uint32_t last_late = 0, group_late = 0;

    void push(const Op &a, const Op &b) {
        bool ok = legal(a, b, flags);
        if (free_slot) {
            if (ok) { ++pairs; free_slot = false; }
        } else free_slot = true;

        if (!pending) { pending = true; return; }
        bool wait = (a.reads & group_late) != 0;
        if (wait && !(a.reads & last_late)) ++bubbles;
        if (ok && (wait || !(b.reads & group_late))) {
            ++scheduled;
            group_late = a.late() | b.late();
            last_late = b.late();
            pending = false;
        } else {
            group_late = last_late = a.late();
        }
    }
};
constexpr unsigned flexible = STEER | SECOND_BRANCH;
constexpr unsigned broad = SECOND_BRANCH | SECOND_MEM | SHARED_MUL;
} // namespace pairing
