// Independent scalar oracle. Drive the public ports, including the memory
// interface, without inspecting the Verilated register file.
#include "Vexn_vector.h"
#include <array>
#include <cstdio>
#include <cstdlib>
#include <random>

using Vec = std::array<uint32_t, 4>;
static std::mt19937 rng(0xeca032);
static Vexn_vector dut;
static unsigned cases, requests;
static bool ram;

static void check(bool ok) {
    if (!ok) {
        std::fprintf(stderr, "vector mismatch case=%u inst=%08x vl=%u type=%x index=%u\n",
                     cases, dut.inst, dut.vl, dut.vtype, dut.index);
        std::exit(1);
    }
}
static void tick() {
    dut.clk = 1;
    dut.eval();
    dut.clk = 0;
    dut.eval();
}
static bool run(uint32_t insn, uint32_t rs = 0, unsigned start = 0,
                Vec *mem = nullptr, int error_at = -1, int expected_fault = 0) {
    for (int t = 0; dut.busy; ++t) { check(t < 4); tick(); }
    dut.inst = insn;
    dut.rs1 = rs;
    dut.vstart = start;
    requests = 0;
    dut.pack_ok = ram;
    dut.valid = 1;
    dut.eval();
    check(dut.legal);
    tick();
    dut.valid = 0;
    // Misaligned addresses and inactive elements must never reach the bus.
    int delay = -1;
    unsigned offset = 0;
    for (unsigned t = 0; !dut.done; ++t) {
        check(t < 512);
        // The translated address may change after acceptance.
        dut.pack_ok = ram && !dut.waiting;
        dut.ready = rng() % 3 != 0;
        dut.eval();
        if (dut.req) {
            check(mem && delay < 0 && dut.addr < 16);
            check((dut.addr & ((1u << dut.size)-1)) == 0);
            check(dut.addr == (unsigned(dut.index) << ((dut.vtype >> 3) & 3)));
            if (!ram) check(dut.size == ((dut.vtype >> 3) & 3));
            if (dut.ready) {
                ++requests;
                delay = rng() % 4;
                offset = dut.addr / 4;
                if (dut.store && dut.index != error_at) {
                    unsigned strobe = ((1u << (1u << dut.size)) - 1) << (dut.addr % 4);
                    check(dut.wstrb == strobe);
                    for (unsigned i = 0; i < 4; ++i) if (strobe >> i & 1) {
                        uint32_t bits = 255u << (8*i);
                        (*mem)[offset] = ((*mem)[offset] & ~bits) | (dut.wdata & bits);
                    }
                }
            }
        }
        dut.response = delay == 0;
        dut.error = dut.response && dut.index == error_at ? 2 : 0;
        dut.rdata = mem ? (*mem)[offset] : 0;
        tick();
        dut.response = dut.ready = dut.error = 0;
        if (delay >= 0) --delay;
    }
    check(dut.fault == expected_fault);
    if (error_at >= 0) check(dut.index == error_at);
    tick();
    check(dut.done && !dut.req);
    bool saturation = dut.saturated;
    dut.finish = 1;
    tick();
    dut.finish = 0;
    dut.eval();
    return saturation;
}

static void config(unsigned sew, unsigned count) {
    run((sew << 23) | 0xf0d7, count);
    check(dut.vl == count);
}
static void transfer(Vec &v, unsigned reg, bool store, bool masked = false,
                     int fault = -1, unsigned start = 0) {
    unsigned width = dut.vtype == 0 ? 0 : dut.vtype == 8 ? 5 : 6;
    run((!masked << 25) | (width << 12) | (reg << 7) | (store ? 0x27 : 7),
        0, start, &v, fault, fault < 0 ? 0 : store ? 7 : 5);
}
static uint32_t read(const Vec &v, unsigned n, unsigned bits) {
    return (v[n*bits/32] >> (n*bits%32)) & (0xffffffffu >> (32-bits));
}
static void write(Vec &v, unsigned n, unsigned bits, uint32_t data) {
    unsigned shift = n*bits%32;
    uint32_t mask = (0xffffffffu >> (32-bits)) << shift;
    auto &word = v[n*bits/32];
    word = (word & ~mask) | ((data << shift) & mask);
}
static uint32_t alu(unsigned fn, uint32_t x, uint32_t y, uint32_t acc,
                    unsigned bits, bool mul, bool select) {
    int32_t sx = int32_t(x << (32-bits)) >> (32-bits);
    int32_t sy = int32_t(y << (32-bits)) >> (32-bits);
    switch (fn) {
    case 0: return x+y;
    case 2: return x-y;
    case 3: return y-x;
    case 4: return x < y ? x : y;
    case 5: return sx < sy ? x : y;
    case 6: return x > y ? x : y;
    case 7: return sx > sy ? x : y;
    case 9: return x & y;
    case 10: return x | y;
    case 11: return x ^ y;
    case 23: return select ? y : x;
    case 24: return x == y;
    case 25: return x != y;
    case 26: return x < y;
    case 27: return sx < sy;
    case 28: return x <= y;
    case 29: return sx <= sy;
    case 30: return x > y;
    case 31: return sx > sy;
    case 37: return mul ? x*y : x << (y%bits);
    case 40: return x >> (y%bits);
    case 41: return sx >> (y%bits);
    case 45: return acc + x*y;
    default: std::abort();
    }
}

// Independent integer reference, with full-width intermediate results.
static int64_t sx(uint32_t x, unsigned width) {
    return int32_t(x << (32-width)) >> (32-width);
}
static int64_t round_shift(int64_t x, unsigned d, unsigned mode) {
    if (!d) return x;
    int64_t divisor = int64_t(1) << d;
    int64_t q = x / divisor, r = x % divisor;
    if (r < 0) { --q; r += divisor; }
    if (mode == 0) return q + (2*r >= divisor);
    if (mode == 1) return q + (2*r > divisor || (2*r == divisor && (q & 1)));
    if (mode == 2) return q;
    return q | (r != 0);
}
static void extended_cases() {
    unsigned total = 0;
    for (unsigned sew = 0; sew < 3; ++sew) {
        const unsigned bits = 8 << sew, count = 128/bits;
        const uint32_t mask = ~0u >> (32-bits);
        for (unsigned k = 0; k < 64; ++k) {
            Vec a, hi, b, m, orig, orig_hi;
            for (Vec *v : {&a,&hi,&b,&m,&orig,&orig_hi})
                for (auto &word : *v) word = rng();
            if (k == 0) {
                a.fill(0x80808080u << (bits-8));
                b = a;
            }
            unsigned n = k < 16 ? count : rng() % (count+1);
            unsigned start = k < 32 ? 0 : rng() % count;
            bool vm = (k & 4) == 0;
            dut.vxrm = k % 4;
            config(sew,count);
            transfer(m,0,false);
            transfer(a,2,false);
            transfer(hi,3,false);
            transfer(b,1,false);
            uint32_t rs = rng();
            auto active = [&](unsigned i) { return i>=start && (vm || read(m,i,1)); };
            auto exercise = [&](unsigned fn, unsigned form, unsigned vs1, Vec expected,
                                Vec upper, bool sat=false, bool red=false, bool custom=false) {
                config(sew,count);
                transfer(orig,4,false);
                transfer(orig_hi,5,false);
                config(sew,n);
                unsigned insn = (fn<<26) | (vm<<25) | (2<<20) | (vs1<<15) |
                                (form<<12) | (4<<7) | (custom ? 11 : 87);
                bool actual_sat = run(insn,rs,red ? 0 : start);
                config(sew,count);
                Vec got{}, high{};
                transfer(got,4,true);
                transfer(high,5,true);
                if (actual_sat != sat || got != expected || high != upper) {
                    std::fprintf(stderr,"sew=%u k=%u op=%08x n=%u start=%u sat=%d/%d\n",
                        bits,k,insn,n,start,actual_sat,sat);
                    for (int j=0;j<4;++j)
                        std::fprintf(stderr,"%08x/%08x hi=%08x/%08x\n",got[j],expected[j],high[j],upper[j]);
                    check(false);
                }
                ++total;
            };
            if (sew < 2) for (unsigned form : {2,6})
            for (unsigned fn : {56,58,59,60,61,62,63}) {
                if (fn == 62 && form == 2) continue;
                Vec lo=orig, high=orig_hi;
                for (unsigned i=0;i<n;++i) if (active(i)) {
                    uint32_t x=read(a,i,bits), y=form==2 ? read(b,i,bits) : rs&mask;
                    int64_t left=x, right=y;
                    if (fn==58 || fn==59 || fn==61 || fn==62) left=sx(x,bits);
                    if (fn==59 || fn==61 || fn==63) right=sx(y,bits);
                    auto &v = i<count/2 ? lo : high;
                    unsigned idx = i%(count/2);
                    uint32_t acc = fn>=60 ? read(v,idx,bits*2) : 0;
                    write(v,idx,bits*2,acc + left*right);
                }
                exercise(fn,form,1,lo,high);
            }
            for (unsigned fn : {0,1,2,3,4,5,6,7,48,49}) {
                if (fn>=48 && sew==2) continue;
                unsigned w=fn>=48 ? bits*2 : bits;
                uint32_t fold=read(b,0,w);
                Vec dest=orig;
                for (unsigned i=0;i<n;++i) if (vm || read(m,i,1)) {
                    uint32_t x=read(a,i,bits);
                    if (fn==49) fold+=sx(x,bits);
                    else if (fn==48) fold+=x;
                    else fold=alu(fn>=1 && fn<=3 ? fn+8 : fn,fold,x,0,bits,false,true)&mask;
                }
                if (n) write(dest,0,w,fold);
                exercise(fn,fn>=48 ? 0 : 2,1,dest,orig_hi,false,true);
            }
            if (sew) for (unsigned sub : {4,5,6,7}) {
                if (sub<6 && sew==1) continue;
                unsigned w=bits/(sub<6 ? 4 : 2);
                Vec dest=orig;
                for (unsigned i=0;i<n;++i) if (active(i)) {
                    uint32_t x=read(a,i,w);
                    write(dest,i,bits,sub&1 ? sx(x,w) : x);
                }
                exercise(18,2,sub,dest,orig_hi);
            }
            for (unsigned fn : {39,42,43,46,47}) for (unsigned f : {0,3,4}) {
                if ((fn>=46 && sew==2) || (fn==39 && f==3)) continue;
                Vec dest=orig;
                unsigned src=f==3 ? k%32 : 1;
                unsigned w=fn>=46 ? bits*2 : bits;
                bool sat=false;
                for (unsigned i=0;i<n;++i) if (active(i)) {
                    uint32_t x=read(i<128/w ? a : hi,i%(128/w),w);
                    uint32_t y=f==3 ? src : f==4 ? rs&mask : read(b,i,bits);
                    int64_t v=fn&1 ? sx(x,w) : int64_t(x);
                    if (fn==39) v*=sx(y,bits);
                    v=round_shift(v,fn==39 ? bits-1 : y%(w),dut.vxrm);
                    if (fn==39 || fn>=46) {
                        int64_t max=mask>>(fn&1), min=fn&1 ? -max-1 : 0;
                        if (v<min) { v=min; sat=true; }
                        if (v>max) { v=max; sat=true; }
                    }
                    write(dest,i,bits,v);
                }
                exercise(fn,f,src,dest,orig_hi,sat);
            }
#ifdef EXN_DP4A
            if (sew == 2) {
                Vec dest=orig;
                for (unsigned i=0;i<n;++i) if (active(i))
                    for (unsigned j=4*i;j<4*i+4;++j)
                        dest[i] += sx(read(a,j,8),8)*sx(read(b,j,8),8);
                exercise(0,0,1,dest,orig_hi,false,false,true);
            }
#endif
        }
    }
    std::printf("PASS mixed-width, reduction, fixed-point and optional dot oracle: %u cases\n",total);
}

int main() {
    dut.rst = 1;
    dut.enabled = 1;
    tick();
    dut.rst = 0;
    for (unsigned sew = 0; sew < 3; ++sew) {
        unsigned bits = 8 << sew, count = 128 / bits;
        for (unsigned form : {0, 3, 4, 2, 6})
        for (unsigned fn : {0,2,3,4,5,6,7,9,10,11,23,24,25,26,27,28,29,30,31,37,40,41,45}) {
            bool mul = form == 2 || form == 6;
            if (mul ? (fn != 37 && fn != 45) : fn == 45) continue;
            if (form == 0 && (fn == 3 || fn == 30 || fn == 31)) continue;
            if (form == 3 && (fn == 2 || (fn >= 4 && fn <= 7) || fn == 26 || fn == 27)) continue;
            for (unsigned k = 0; k < 32; ++k) {
                Vec mask, a, b, dest, got{};
                for (Vec *v : {&mask,&a,&b,&dest}) for (auto &w : *v) w = rng();
                config(sew,count);
                transfer(mask,0,false);
                transfer(b,1,false);
                transfer(a,2,false);
                transfer(dest,3,false);
                unsigned vl = k < 8 ? count : rng() % (count+1);
                unsigned start = k < 16 ? 0 : rng() % count;
                config(sew,vl);
                bool vm = k & 1;
                unsigned vs1 = form == 3 ? rng()%32 : 1;
                unsigned vs2 = fn == 23 && vm ? 0 : 2;
                uint32_t rs = rng();
                unsigned vd = k & 2 ? 2 : 3;
                Vec expected = vd == 2 ? a : dest;
                for (unsigned n = start; n < vl; ++n) {
                    bool selected = vm || read(mask,n,1);
                    if (!selected && fn != 23) continue;
                    uint32_t x = read(a,n,bits);
                    uint32_t y = form == 3 ? uint32_t(int32_t(vs1 << 27) >> 27) :
                                 form >= 4 ? rs : read(b,n,bits);
                    y &= 0xffffffffu >> (32-bits);
                    auto z = alu(fn,x,y,read(expected,n,bits),bits,mul,selected);
                    write(expected,n,fn >= 24 && fn <= 31 ? 1 : bits,z);
                }
                uint32_t op = (fn<<26) | (vm<<25) | (vs2<<20) | (vs1<<15) | (form<<12) | (vd<<7) | 0x57;
                run(op,rs,start);
                config(sew,count);
                transfer(got,vd,true);
                if (got != expected) dut.inst = op;
                check(got == expected);
                ram = ++cases & 1;
            }
        }
        Vec src{0xf145789a,0x80241020,0x45720304,0x1203080c}, dst{}, pattern{0x5555,0,0,0};
        config(sew,count);
        transfer(pattern,0,false);
        transfer(dst,1,false);
        transfer(src,1,false,true);
        transfer(dst,1,true);
        for (unsigned i=0;i<count;++i) check(read(dst,i,bits) == (i%2 ? 0 : read(src,i,bits)));
        transfer(src,1,false);
        dst.fill(0xeeeeeeee);
        transfer(dst,1,true,true);
        for (unsigned i=0;i<count;++i)
            check(read(dst,i,bits) == (i%2 ? (0xeeeeeeeeu >> (32-bits)) : read(src,i,bits)));
        if (sew != 0) {
            unsigned field = (sew == 1 ? 5u : 6u) << 12;
            run(0x02000087 | field,1,0,nullptr,-1,4);
            run(0x020000a7 | field,1,0,nullptr,-1,6);
            Vec none{};
            transfer(none,0,false);
            run(0x87 | field,1);
            run(0xa7 | field,1);
        }
        // Check fallback, packed bus faults and restart at the first
        // element of the failed word. Never reissue the completed prefix.
        ram = false;
        transfer(src,1,false);
        check(requests == count);
        ram = true;
        transfer(dst,1,true);
        check(requests == 4 && dst == src);
        Vec partial{};
        transfer(partial,1,false);
        unsigned word = 4 >> sew;
        transfer(src,1,false,false,word);
        check(requests == 2);
        transfer(partial,1,true);
        check(partial[0] == src[0] && !partial[1] && !partial[2] && !partial[3]);
        transfer(src,1,false,false,-1,word);
        check(requests == 3);
        partial.fill(0);
        transfer(partial,1,true,false,word);
        check(requests == 2 && partial[0] == src[0] && !partial[1]);
        transfer(partial,1,true,false,-1,word);
        check(requests == 3 && partial == src);
        if (sew < 2) {
            transfer(pattern,0,false);
            transfer(partial,1,true,true);
            check(requests == count/2);
            config(sew,count-1);
            transfer(src,1,false);
            check(requests == 3+word-1);
            config(sew,count);
        }
        ram = false;
        Vec zero{};
        transfer(zero,1,false);
        dst.fill(0);
        transfer(src,1,false,false,2);
        transfer(dst,1,true);
        for (unsigned i=0;i<count;++i)
            check(read(dst,i,bits) == (i<2 ? read(src,i,bits) : 0));
        transfer(src,1,false,false,-1,2);
        dst.fill(0);
        transfer(dst,1,true,false,2);
        for (unsigned i=0;i<count;++i)
            check(read(dst,i,bits) == (i<2 ? read(src,i,bits) : 0));
        transfer(dst,1,true,false,-1,2);
        check(dst == src);
    }
    extended_cases();
    std::printf("PASS vector scalar oracle: %u arithmetic cases, masked loads and bus faults\n", cases);
}
