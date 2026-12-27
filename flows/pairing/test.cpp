#include "model.hpp"
#include <cassert>

using namespace pairing;

int main() {
    // ADD and ADDI, including x0 and immediates that look like rs2.
    Op a = decode(0, 0x002081b3, 4); // add x3,x1,x2
    Op b = decode(4, 0x00308213, 4); // addi x4,x1,3
    assert(legal(a, b, 0));
    assert(!legal(a, b, BLOCK4) && legal(a, b, BLOCK8));
    assert(!legal(a, b, ONE_WRITE));
    assert(!legal(a, decode(4, 0x00018213, 4), 0)); // RAW
    assert(!legal(a, decode(4, 0x00008193, 4), 0)); // WAW
    assert(legal(a, decode(4, 0x00010093, 4), 0));  // WAR
    assert(legal(decode(0, 0x13, 2), decode(2, 0x13, 2), BLOCK4));
    assert(!legal(a, decode(6, 0x13, 2), 0));       // discontinuity
    assert(!legal(a, decode(4, 0x02004033, 4), broad)); // div
    assert(!legal(a, decode(4, 0x0f, 4), broad));     // fence
    assert(legal(a, decode(4, 0x63, 4), SECOND_BRANCH|COND_ONLY));
    assert(!legal(a, decode(4, 0x6f, 4), SECOND_BRANCH|COND_ONLY));
    assert(!legal(decode(0, 0x63, 4), b, broad));
    Op load = decode(0, 0x0000a183, 4); // lw x3,0(x1)
    assert(!legal(load, decode(4, 0x0000a203, 4), broad));
    assert(legal(load, decode(4, 0x0000a203, 4), broad|TWO_LOADS));
    assert(!legal(load, decode(4, 0x0020a023, 4), broad|TWO_LOADS));

    // Four independent instructions yield two disjoint pairs.
    Policy p{"test",0};
    for (unsigned i=0; i<3; ++i)
        p.push(decode(i*4, 0x13, 4), decode(i*4+4, 0x13, 4));
    assert(p.pairs==2 && p.scheduled==2 && p.bubbles==0);

    // Collapsing [load, independent] exposes a new load-use bubble.
    Policy q{"test",0};
    q.push(load,b);
    q.push(b,decode(8,0x00018213,4));
    q.push(decode(8,0x00018213,4),decode(12,0x73,4));
    assert(q.scheduled==1 && q.bubbles==1);
    // An existing immediate dependency is already in measured cycles.
    Policy r{"test",0};
    r.push(load,decode(4,0x00018213,4));
    r.push(decode(4,0x00018213,4),decode(8,0x73,4));
    assert(r.scheduled==0 && r.bubbles==0);
}
