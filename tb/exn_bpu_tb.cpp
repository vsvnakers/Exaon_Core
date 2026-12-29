#include "Vexn_bpu.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <random>

static void expect(bool ok, const char *what) {
  if (!ok) {
    std::fprintf(stderr, "BPU check failed: %s\n", what);
    std::exit(1);
  }
}

static void tick(Vexn_bpu &d) {
  d.clk = 0;
  d.eval();
  d.clk = 1;
  d.eval();
}

// Encode byte offsets independently of the RTL halfword-PC arithmetic.
static uint32_t jal(uint32_t off) {
  return 0x6f | ((off & 0x100000) << 11) | ((off & 0x7fe) << 20)
         | ((off & 0x800) << 9) | (off & 0xff000);
}
static uint32_t branch(uint32_t off) {
  return 0x63 | ((off & 0x1000) << 19) | ((off & 0x7e0) << 20)
         | ((off & 0x1e) << 7) | ((off & 0x800) >> 4);
}

int main() {
  Vexn_bpu d;
  d.first_compressed = 0;
  d.call_pending = 0;
  d.pending_link = 0;
  d.rst = 1;
  d.upd_direct = d.upd_backward = 0;
  d.flush = d.upd_valid = d.call_in_ex = 0;
  tick(d);
  d.rst = 0;
  std::mt19937 rng(0x45584e);
  for (int i = 0; i < 8192; ++i) {
    uint32_t pc = rng() & ~1u, pc2 = pc + (i & 1 ? 2 : 4);
    uint32_t j = (rng() & 0x1ffffe) - 0x100000u;
    uint32_t b = (i << 1) - 0x1000u;
    b = (b & 0x1ffe) | ((b & 0x1000) ? 0xffffe000u : 0u);
    d.pred_pc_hw = pc >> 1;
    d.pred2_pc_hw = pc2 >> 1;
    d.pred_inst = jal(j);
    d.pred2_inst = branch(b);
    d.eval();
    expect(d.pred_taken && d.pred_target == pc + j, "cold jump");
    expect(d.pred2_taken == (b >> 31) && d.pred2_target == pc2 + b, "cold branch");
  }

  d.pred_pc_hw = 0x1000;
  d.pred2_pc_hw = 0x1000 ^ 0x41; // Same XOR index, distinct tag at INDEX_BITS=6.
  d.pred_inst = d.pred2_inst = branch(8);
  d.upd_pc_hw = d.pred_pc_hw;
  d.upd_target_hw = 0x1004;
  d.upd_valid = d.upd_is_ctrl = d.upd_is_cond = d.upd_taken = 1;
  d.upd_is_rvc = d.upd_is_call = d.upd_is_ret = 0;
  tick(d);
  expect(d.pred_taken && !d.pred2_taken, "allocate taken entry");
  d.upd_pc_hw = d.pred2_pc_hw;
  d.upd_taken = 0;
  tick(d);
  expect(d.pred_taken, "alias miss must not train resident entry");
  d.upd_is_cond = 0;
  d.upd_direct = d.upd_taken = 1;
  tick(d);
  expect(d.pred_taken, "direct JAL must not evict resident branch");
  d.upd_is_cond = d.upd_backward = 1;
  d.upd_direct = 0;
  d.pred2_inst = branch(-8);
  d.upd_target_hw = d.pred2_pc_hw - 4;
  tick(d);
  expect(d.pred_taken && d.pred2_taken, "static backward hit preserves resident");
  d.upd_taken = d.upd_backward = 0;
  d.upd_pc_hw = d.pred_pc_hw;
  tick(d);
  expect(!d.pred_taken, "weak taken to weak not-taken");
  d.upd_pc_hw = d.pred2_pc_hw;
  d.upd_backward = 1;
  tick(d);
  expect(!d.pred2_taken, "backward miss allocates not-taken");
  d.upd_taken = 1;
  tick(d);
  expect(d.pred2_taken && d.pred2_target == (d.pred2_pc_hw - 4u) * 2,
         "learned backward direction and target");
  d.upd_is_cond = d.upd_backward = 0;
  d.upd_valid = 0;
  d.upd_pc_hw = 0x2001;
  d.call_in_ex = d.upd_is_call = d.upd_is_rvc = 1;
  d.pred_inst = 0x00008067; // jalr x0,0(x1)
  d.pred2_inst = 0x00028067; // jalr x0,0(x5)
  tick(d);
  expect(d.pred_taken && d.pred2_taken && d.pred2_target == 0x4004, "compressed call bypass");
  d.call_pending = 1;
  d.pending_link = 0x123;
  d.eval();
  expect(d.pred_taken && d.pred_target == 0x246 && d.pred2_target == 0x246,
         "younger ID call overrides EX without mutating stack");
  d.call_pending = 0;
  d.call_in_ex = 0;
  d.eval();
  expect(!d.pred_taken, "stalled call cannot push");
  d.call_in_ex = d.upd_valid = d.upd_taken = 1;
  tick(d);
  d.call_in_ex = d.upd_valid = d.upd_is_call = 0;
  d.eval();
  expect(d.pred_taken && d.pred_target == 0x4004, "stored return");
  d.flush = 1;
  tick(d);
  expect(!d.pred_taken && !d.pred2_taken, "flush stack and targets");
  // Conditional and indirect entries at the same PC must never supply
  // each other's target, even after the underlying instruction changes.
  d.flush = 0;
  d.upd_pc_hw = d.pred_pc_hw = d.pred2_pc_hw = 0x102;
  d.upd_target_hw = 0x777;
  d.upd_valid = d.upd_is_ctrl = d.upd_taken = 1;
  d.pred_inst = 0x00010067; // jalr x0,0(x2)
  d.pred2_inst = branch(8);
  tick(d);
  expect(d.pred_taken && d.pred_target == 0xeee && !d.pred2_taken, "indirect only");
  d.upd_is_cond = 1;
  tick(d);
  expect(d.pred_target == 0xeee && d.pred2_taken && d.pred2_target == 0x20c,
         "independent tables and decoded target");
  d.pred_inst = 0x13;
  d.pred2_inst = jal(16);
  d.eval();
  expect(!d.pred_taken && d.pred2_target == 0x214, "ignore stale targets");
  d.flush = 1;
  d.pred_inst = 0x00010067;
  d.pred2_inst = branch(8);
  tick(d);
  expect(!d.pred_taken && !d.pred2_taken, "flush both tables");
  d.flush = 0;
  d.pred_inst = d.pred2_inst = branch(8);
  d.upd_pc_hw = d.pred_pc_hw = d.pred2_pc_hw = 0x17;
  for (int i = 0; i < 40; ++i) {
    d.upd_taken = !(i & 1);
    d.eval();
    if (i >= 16)
      expect(d.pred_taken == d.upd_taken && d.pred2_taken == d.upd_taken,
             "local history learns alternating outcomes on both ports");
    tick(d);
  }
  d.flush = 1;
  tick(d);
  expect(!d.pred_taken && !d.pred2_taken, "clear local choice on flush");
  std::puts("PASS exn_bpu: cold targets, alias isolation, training, RAS and flush");
}
